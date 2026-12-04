class_name SpotBoard
extends Node
# Which enemies each team has spotted, and until when (the Lookout's spyglass writes it). Read by:
#   - bots: a spotted enemy is noticed wherever the bot looks (BotBrain asks noticed()); shooting still needs sight;
#   - this screen: a ring over a spotted enemy, through walls, and the enemy on the minimap, while the local player's
#     team has it spotted.
# One board a match (group GROUP), made on first use. It keeps its own clock on physics frames (deterministic).

const GROUP := &"role_spot_board"
## The ring: this share of the view's height (EnemyCue's diamond is 3.2 %; the ring goes round it)
const RING_SHARE: float = 0.05
const RING_INNER: float = 0.78
const RIM_COLOR := Color(0.04, 0.04, 0.07)

## unit -> {team: expiry on this board's clock}
var spots: Dictionary = {}
## unit -> the unit that spotted it last (the HUD and the tests read it)
var spotted_by: Dictionary = {}
## Lane deadeye, contract 4: unit -> {team: expiry}: the Deadeye's Spyglass Mark. A marked unit takes MARK_DAMAGE times
## the damage from the marking team (mark_damage, the one line at the top of HealthComponent.take_damage). The server
## and the offline game hold it; a client needs only the spot (EV_SPOT) to draw it.
var marks: Dictionary = {}
const MARK_DAMAGE: float = 1.15
var clock: float = 0.0
## How many enemies were spotted (each spot of each enemy counts once)
var spot_count: int = 0

var _marks: Dictionary = {} # unit -> MeshInstance3D
var _overlay: Overlay = null
static var _ring: ArrayMesh = null

## The board of this tree (made when there is none)
static func of(tree: SceneTree) -> SpotBoard:
	# the live board first: `noticed` reads it, and a board left by an earlier scene must not take the spots
	if _live != null and is_instance_valid(_live) and _live.is_inside_tree() and _live.get_tree() == tree and not _live.is_queued_for_deletion():
		return _live
	var board: SpotBoard = null
	for node in tree.get_nodes_in_group(GROUP):
		if not node.is_queued_for_deletion():
			board = node as SpotBoard
	if board:
		_live = board
	else:
		board = SpotBoard.new()
		board.name = "SpotBoard"
		(tree.current_scene if tree.current_scene else tree.root).add_child(board)
	return board

## Whether `team` has `unit` spotted now (false when no board exists: nobody spotted anything). Bots ask this for
## every enemy every frame: it reads the live board without a tree search.
static func noticed(unit: Node, team: int) -> bool:
	return _live != null and is_instance_valid(_live) and _live.is_spotted(unit, team)

static var _live: SpotBoard = null

func _ready() -> void:
	add_to_group(GROUP)
	_live = self

func _exit_tree() -> void:
	if _live == self:
		_live = null

func spot(unit: BaseCharacter, team: int, seconds: float, by: BaseCharacter = null) -> void:
	if by and not is_spotted(unit, team):
		KitCharge.on_spot(by) # feature kits: a fresh spot charges the spotter's big moment
	if not spots.has(unit):
		spots[unit] = {}
	spots[unit][team] = maxf(float(spots[unit].get(team, 0.0)), clock + seconds)
	spotted_by[unit] = by
	spot_count += 1

## The Spyglass Mark: a spot that also makes `unit` take more damage from `team` for `seconds`
func mark(unit: BaseCharacter, team: int, seconds: float, by: BaseCharacter = null) -> void:
	spot(unit, team, seconds, by)
	if not marks.has(unit):
		marks[unit] = {}
	marks[unit][team] = maxf(float(marks[unit].get(team, 0.0)), clock + seconds)

func is_marked_by(unit: Node, team: int) -> bool:
	return marks.has(unit) and float((marks[unit] as Dictionary).get(team, -1.0)) > clock

## Contract 4: whether any team holds a mark on `unit` now
static func is_marked(unit: BaseCharacter) -> bool:
	if _live == null or not is_instance_valid(_live) or not _live.marks.has(unit):
		return false
	for team: int in _live.marks[unit]:
		if _live.is_marked_by(unit, team):
			return true
	return false

## Contract 6 (ruling R-7), HealthComponent.take_damage's first line: the damage `unit` takes from `attacker`. A unit
## marked by the attacker's team takes MARK_DAMAGE times `amount`. Ruling R-6: the mark never makes a one-shot, so a
## hit that was under RoleCombat.MIN_HEALTH stays under it (79 at most). Only the Long Rifle's full-charge head shot
## (already a KO before the mark) may kill from full health.
static func mark_damage(unit: Node, attacker: Node, amount: float, _is_headshot: bool = false) -> float:
	if _live == null or attacker == null or amount <= 0.0 or not is_instance_valid(_live) or not is_instance_valid(attacker):
		return amount
	var team: Variant = attacker.get(&"team")
	if team == null or not _live.is_marked_by(unit, int(team)):
		return amount
	var out := amount * MARK_DAMAGE
	return minf(out, RoleCombat.MIN_HEALTH - 1.0) if amount < RoleCombat.MIN_HEALTH else out

func is_spotted(unit: Node, team: int) -> bool:
	if not spots.has(unit):
		return false
	return float((spots[unit] as Dictionary).get(team, -1.0)) > clock and not (unit as BaseCharacter).health_component.is_dead

## Seconds a spot by `team` on `unit` has left (0: none)
func left(unit: Node, team: int) -> float:
	return maxf(0.0, float((spots.get(unit, {}) as Dictionary).get(team, 0.0)) - clock)

func _physics_process(delta: float) -> void:
	clock += delta
	for unit in spots.keys():
		if not is_instance_valid(unit) or (unit as BaseCharacter).health_component.is_dead:
			spots.erase(unit) # a spot ends with the life it was on
			marks.erase(unit)
			spotted_by.erase(unit)

func _process(_delta: float) -> void:
	var me := EnemyCue.viewer(get_tree())
	var camera := get_viewport().get_camera_3d()
	for unit in _marks.keys():
		if not is_instance_valid(unit) or me == null or not is_spotted(unit, me.team):
			if is_instance_valid(_marks[unit]):
				(_marks[unit] as Node).queue_free()
			_marks.erase(unit)
	if me == null:
		return
	_attach_overlay()
	for unit in spots.keys(): # untyped: a unit freed since the last physics frame is still a key here
		if not is_instance_valid(unit) or not is_spotted(unit, me.team):
			continue
		if not _marks.has(unit):
			_marks[unit] = _make_mark(unit)
		var mark := _marks[unit] as MeshInstance3D
		if camera:
			var head: Vector3 = (unit as Node3D).global_position + Vector3(0.0, 1.8, 0.0)
			var tall := maxf(0.1, (head - camera.global_position).dot(-camera.global_transform.basis.z)) * 2.0 * tan(deg_to_rad(camera.fov) * 0.5) * RING_SHARE
			mark.scale = Vector3.ONE * tall
			mark.global_position = head + Vector3(0.0, tall * 0.55, 0.0)

# The minimap (FeelLayer's) gets an overlay that draws the spotted enemies: the minimap itself is left as it is
func _attach_overlay() -> void:
	if _overlay != null and is_instance_valid(_overlay):
		return
	var layer := get_tree().current_scene.get_node_or_null("FeelLayer") if get_tree().current_scene else null
	var minimap: Minimap = layer.get("minimap") as Minimap if layer else null
	if minimap == null:
		return
	_overlay = Overlay.new()
	_overlay.name = "SpotOverlay"
	_overlay.board = self
	_overlay.minimap = minimap
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minimap.add_child(_overlay)

## Draws, on the minimap, every enemy the local player's team has spotted: a dot in its colour inside a dark ring
class Overlay extends Control:
	var board: SpotBoard = null
	var minimap: Minimap = null

	func _process(_delta: float) -> void:
		queue_redraw()

	## The units drawn now (the checks read it)
	func shown() -> Array:
		var me := EnemyCue.viewer(get_tree())
		if me == null or board == null:
			return []
		return board.spots.keys().filter(func(unit) -> bool: return is_instance_valid(unit) and board.is_spotted(unit, me.team)) # untyped: a freed unit may still be a key

	func _draw() -> void:
		for unit: BaseCharacter in shown():
			var at := Minimap.to_widget(unit.global_position, minimap.extent, minimap.size)
			draw_circle(at, Minimap.UNIT_RADIUS + 2.2, SpotBoard.RIM_COLOR)
			draw_circle(at, Minimap.UNIT_RADIUS, TeamPalette.color(unit.team).lightened(0.2))

func _make_mark(unit: BaseCharacter) -> MeshInstance3D:
	var mark := MeshInstance3D.new()
	mark.name = "SpotMark"
	mark.mesh = ring_mesh()
	mark.top_level = true
	mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var rim := StandardMaterial3D.new()
	var fill := StandardMaterial3D.new()
	for m: StandardMaterial3D in [rim, fill]:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.billboard_keep_scale = true
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.no_depth_test = true # through walls: that is what a spot gives
		m.render_priority = 6
	rim.albedo_color = RIM_COLOR
	fill.albedo_color = TeamPalette.color(unit.team)
	mark.set_surface_override_material(0, rim)
	mark.set_surface_override_material(1, fill)
	unit.add_child(mark)
	return mark

## A ring 1 across: a dark outer band round a coloured band (a different shape from the diamond and the chevron)
static func ring_mesh() -> ArrayMesh:
	if _ring:
		return _ring
	_ring = ArrayMesh.new()
	var bands := [[0.5, 0.5 * 0.92 * RING_INNER], [0.5 * 0.92, 0.5 * RING_INNER]]
	for band: Array in bands:
		var verts := PackedVector3Array()
		var steps := 24
		for i in steps:
			var a0 := TAU * i / steps
			var a1 := TAU * (i + 1) / steps
			var o0 := Vector3(cos(a0), sin(a0), 0.0)
			var o1 := Vector3(cos(a1), sin(a1), 0.0)
			verts.append_array([o0 * band[0], o1 * band[0], o0 * band[1], o0 * band[1], o1 * band[0], o1 * band[1]])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		_ring.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _ring

class_name MarkCue
extends Control
# Lane deadeye (brief 2, "F Spyglass Mark"): what the TEAM sees of a marked foe. The HUD calls follow() once a frame
# (one line); this node, a child of the HUD, then draws for every foe the viewer's team has spotted (SpotBoard: a
# client gets its spots by EV_SPOT, so a mate's mark shows here too):
#   - behind cover, in the view: an OUTLINE through the wall (shaders/mark_xray.gdshader, two passes chained after the
#     unit's team outline). Only while cover hides chest and head from the camera: a foe in plain sight keeps his look;
#   - out of the view (behind, beside, above): an ARROW at the screen edge that points at him.
# SpotBoard's ring over the head and the minimap dot stay as they are. Colours: kit.PALETTE glass_warm (the Deadeye's
# colour: the glint, the charge ring) and the board's dark rim.

const NODE_NAME := "MarkCue"
const XRAY := preload("res://shaders/mark_xray.gdshader")
const COLOR := Color("ffd98a") ## kit.PALETTE glass_warm
const FILL := Color(0.04, 0.04, 0.07, 0.55) ## the shape inside the outline: SpotBoard.RIM_COLOR, half clear
const WIDTH_PX: float = 3.0
## The arrows sit on a frame this share of the view's height inside the screen edge
const INSET_SHARE: float = 0.07
## An arrow's length, as a share of the view's height (2.6 %: 20 px at 768)
const ARROW_SHARE: float = 0.026
## Cover must hide a foe this long before the outline comes on (a foe who runs past a post does not blink)
const HIDE_S: float = 0.12
## Where on the body the camera's sight is tried (metres up): chest, head
const SIGHT_UP: Array[float] = [1.1, 1.65]

## The suite's seat: a team to draw for when no Player is in the tree (-1: the local player's team)
var forced_team: int = -1
var _hidden_for: Dictionary = {} # unit -> seconds cover has hidden it
var _lit: Dictionary = {} # unit -> the team-outline material the pair hangs on
var _arrows: Array = [] # [{unit, at, dir, alpha}] of this frame
static var _outer: ShaderMaterial = null

## The HUD hook
static func follow(hud: Node, _viewer: BaseCharacter) -> void:
	if hud.get_node_or_null(NODE_NAME) == null:
		var cue := MarkCue.new()
		cue.name = NODE_NAME
		cue.set_anchors_preset(Control.PRESET_FULL_RECT)
		cue.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hud.add_child(cue)

## The pair of passes: the wide bright hull, then the dim shape over it
static func xray_material() -> ShaderMaterial:
	if _outer == null:
		_outer = ShaderMaterial.new()
		_outer.shader = XRAY
		_outer.render_priority = 4
		_outer.set_shader_parameter("mark_color", COLOR)
		_outer.set_shader_parameter("width_px", WIDTH_PX)
		var inner := ShaderMaterial.new()
		inner.shader = XRAY
		inner.render_priority = 5
		inner.set_shader_parameter("mark_color", FILL)
		inner.set_shader_parameter("width_px", 0.0)
		_outer.next_pass = inner
	return _outer

## The arrows drawn now: [{unit, at (px), dir (unit vector, screen), alpha}]
func arrows() -> Array:
	return _arrows

## Whether `unit` wears the through-cover outline now
func outlined(unit: Node) -> bool:
	return _lit.has(unit)

func _team() -> int:
	if forced_team >= 0:
		return forced_team
	var me := EnemyCue.viewer(get_tree())
	return me.team if me else -1

func _process(delta: float) -> void:
	step(delta)

## One frame (the suite calls it with its own delta)
func step(delta: float) -> void:
	var board := get_tree().get_first_node_in_group(SpotBoard.GROUP) as SpotBoard
	var camera := get_viewport().get_camera_3d()
	var team := _team()
	var had_arrows := not _arrows.is_empty()
	_arrows = []
	var live := {}
	if board and camera and team >= 0:
		var view := get_viewport().get_visible_rect().size
		var space := camera.get_world_3d().direct_space_state
		for unit in board.spots.keys(): # untyped: a freed unit may still be a key
			if not is_instance_valid(unit) or not board.is_spotted(unit, team):
				continue
			var foe := unit as BaseCharacter
			var chest := foe.global_position + Vector3(0.0, SIGHT_UP[0], 0.0)
			var on_screen := not camera.is_position_behind(chest) and Rect2(Vector2.ZERO, view).has_point(camera.unproject_position(chest))
			if not on_screen:
				_arrows.append(_arrow(camera, chest, view, clampf(board.left(foe, team), 0.0, 1.0), foe))
				continue
			var hidden := true
			for up in SIGHT_UP:
				if space.intersect_ray(PhysicsRayQueryParameters3D.create(camera.global_position, foe.global_position + Vector3(0.0, up, 0.0), 1)).is_empty():
					hidden = false
			_hidden_for[foe] = float(_hidden_for.get(foe, 0.0)) + delta if hidden else 0.0
			if float(_hidden_for[foe]) >= HIDE_S:
				live[foe] = true
	for unit in _lit.keys():
		if not live.has(unit):
			_unlight(unit)
	for unit in live:
		_light(unit)
	for unit in _hidden_for.keys():
		if not is_instance_valid(unit) or (not live.has(unit) and float(_hidden_for[unit]) <= 0.0):
			_hidden_for.erase(unit)
	if had_arrows or not _arrows.is_empty():
		_place_arrows()

func _arrow(camera: Camera3D, point: Vector3, view: Vector2, alpha: float, unit: Node) -> Dictionary:
	var local := camera.global_transform.affine_inverse() * point
	var dir := Vector2(local.x, -local.y)
	dir = Vector2(0.0, 1.0) if dir.length() < 0.001 else dir.normalized() # straight behind: the arrow points down
	var half := view * 0.5 - Vector2.ONE * view.y * INSET_SHARE
	var reach := minf(half.x / maxf(absf(dir.x), 0.0001), half.y / maxf(absf(dir.y), 0.0001))
	return {"unit": unit, "at": view * 0.5 + dir * reach, "dir": dir, "alpha": alpha}

## The arrows of this frame as MarkArrow children (one each, made on need, hidden when not used): this node draws
## nothing itself, so the HUD audits read each arrow's own box (calmhud, playui_death)
func _place_arrows() -> void:
	var length := get_viewport().get_visible_rect().size.y * ARROW_SHARE
	var pool := get_children().filter(func(n: Node) -> bool: return n is MarkArrow)
	for i in maxi(pool.size(), _arrows.size()):
		if i >= pool.size():
			var made := MarkArrow.new()
			made.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(made)
			pool.append(made)
		var arrow := pool[i] as MarkArrow
		if i < _arrows.size():
			var a: Dictionary = _arrows[i]
			arrow.show_at(a.at, a.dir, length, a.alpha)
		else:
			arrow.visible = false

## The boxes the arrows draw in now (px; the HUD audits' drawn_rects() convention)
func drawn_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for n in get_children():
		if n is MarkArrow and (n as Control).visible:
			out.append((n as Control).get_global_rect())
	return out

## The team-outline material of `unit` (CharacterVisual puts one on every mesh of the model), or null
func _outline_of(unit: Node) -> ShaderMaterial:
	for node in unit.find_children("*", "MeshInstance3D", true, false):
		var overlay := (node as MeshInstance3D).material_overlay as ShaderMaterial
		if overlay and overlay.shader == ToonKit.OUTLINE_SHADER:
			return overlay
	return null

func _light(unit: Node) -> void:
	var held: ShaderMaterial = _lit.get(unit)
	if held != null and held.next_pass == xray_material():
		return
	var overlay := _outline_of(unit) # asked again when the model was rebuilt (a new skin, a role change)
	if overlay:
		overlay.next_pass = xray_material()
		_lit[unit] = overlay

func _unlight(unit: Variant) -> void:
	var held: ShaderMaterial = _lit.get(unit)
	if held != null and held.next_pass == xray_material():
		held.next_pass = null
	_lit.erase(unit)

func _exit_tree() -> void:
	for unit in _lit.keys():
		_unlight(unit)

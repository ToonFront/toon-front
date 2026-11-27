class_name KingOfTheHillMode
extends QuickMode
# King of the hill with a moving point (GAME_DESIGN 10, Quick). One hill: a capture point that stands on the map's
# hill spots in turn (ArenaMap.hill_spots, on the middle line), HILL_SECONDS on each, then round again. A side takes
# it as it takes a conquest flag; while it holds it uncontested, the other side loses a ticket every BLEED_SECONDS.
# A respawn costs its side a ticket, as in conquest and team deathmatch: the fight sets the pace and the hill decides
# who wins. A hill-only score ended a one-sided match in 2:30 and an even one at the cap (feature modes, PROGRESS.md).
# When the hill moves it is neutral again, and every bot that was going for it or holding it plans afresh. The spot is a pure function of the match clock, so a client (which runs no rules)
# places the hill from the snapshot's time; the snapshot carries its owner and progress like any flag's.
# The hill is put in the map's Flags as the map loads (place_hill, from MatchModes.load_map), so the HUD, the
# minimap, the squad commanders and the netcode take it as a flag from the start. Its id is the middle flag's.

const HILL_SECONDS: float = 60.0
const BLEED_SECONDS: float = 2.0
const NODE_NAME := "CapturePointHill"

var hill: CapturePoint = null
var _spot_index: int = 0
var _bleed_timer: float = 0.0
var _shown_bleed: Array[float] = [0.0, 0.0]
var _resync_frame: int = -1

## The hill, at the map's first spot, in the map's Flags (before the map enters the tree)
static func place_hill(map: MapRoot) -> CapturePoint:
	var flags := map.get_node_or_null("Flags") as Node3D
	if flags == null:
		flags = Node3D.new()
		flags.name = "Flags"
		map.add_child(flags)
	var point := MapRoot.CAPTURE_POINT.instantiate() as CapturePoint
	point.name = NODE_NAME
	point.point_id = "bravo"
	point.point_name = "the hill"
	point.short_name = "H"
	var spots := spots_of(map.def)
	point.position = spots[0] if not spots.is_empty() else Vector3.ZERO
	flags.add_child(point)
	return point

static func spots_of(def: MapDef) -> Array:
	var listed: Variant = def.get("hill_spots") if def else null
	return listed if listed is Array else []

func id() -> StringName:
	return MatchModes.KOTH

func rules_line() -> String:
	return "king of the hill: hold the moving hill, a respawn costs a ticket"

func hill_seconds() -> float:
	return HILL_SECONDS

func bleed_seconds() -> float:
	return BLEED_SECONDS

func spots() -> Array:
	return spots_of(MapRegistry.active())

## Where the hill stands at match time `t`
func spot_at(t: float) -> Vector3:
	var all := spots()
	return all[_index_at(t)] if not all.is_empty() else Vector3.ZERO

func _index_at(t: float) -> int:
	return int(floorf(maxf(0.0, t) / HILL_SECONDS)) % maxi(1, spots().size())

func setup() -> void:
	for node in get_tree().get_nodes_in_group("capture_points"):
		if (node as Node).name == NODE_NAME:
			hill = node as CapturePoint
	super.setup()

func dress_hud(hud: HUD) -> void:
	super.dress_hud(hud)
	hud.flag_a_badge.visible = false
	hud.flag_c_badge.visible = false
	hud.flag_b_badge.letter = "H"
	hud.flag_b_badge.queue_redraw()

func _physics_process(delta: float) -> void:
	if hill and gm and not gm.is_game_over:
		if _resync_frame >= 0 and Engine.get_physics_frames() >= _resync_frame:
			_resync()
		var index := _index_at(gm.match_time)
		if index != _spot_index:
			_move_to(index)
	super._physics_process(delta)

func rules(delta: float) -> void:
	if hill == null:
		return
	var loser := -1
	if not hill.is_contested and hill.current_owner != CapturePoint.OwnerTeam.NEUTRAL:
		loser = BaseCharacter.Team.RED if hill.current_owner == CapturePoint.OwnerTeam.BLUE else BaseCharacter.Team.BLUE
	var bleed: Array[float] = [BLEED_SECONDS if loser == BaseCharacter.Team.BLUE else 0.0, BLEED_SECONDS if loser == BaseCharacter.Team.RED else 0.0]
	if bleed != _shown_bleed:
		_shown_bleed = bleed
		gm.bleed_rates_updated.emit(bleed[0], bleed[1])
	if loser < 0:
		_bleed_timer = 0.0
		return
	_bleed_timer += delta
	if _bleed_timer < BLEED_SECONDS:
		return
	_bleed_timer -= BLEED_SECONDS
	if loser == BaseCharacter.Team.BLUE:
		gm.blue_tickets = maxi(0, gm.blue_tickets - 1)
	else:
		gm.red_tickets = maxi(0, gm.red_tickets - 1)
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	gm.check_game_over()

# The hill goes to spot `index`: neutral, nobody in it until the physics says who stands in the new ring, and the
# bots that were after it plan again
func _move_to(index: int) -> void:
	_spot_index = index
	var old := hill.current_owner
	hill.global_position = spots()[index]
	hill.current_owner = CapturePoint.OwnerTeam.NEUTRAL
	hill.capture_progress = 0.0
	hill.is_contested = false
	hill.blue_occupants.clear()
	hill.red_occupants.clear()
	_resync_frame = Engine.get_physics_frames() + 1 # the area's overlaps are known after the next physics step
	_bleed_timer = 0.0
	if old != CapturePoint.OwnerTeam.NEUTRAL:
		hill.ownership_changed.emit(CapturePoint.OwnerTeam.NEUTRAL, old)
	_paint_apron()
	for node in get_tree().get_nodes_in_group("characters"):
		var brain := (node as Node).get_node_or_null("BotBrain") as BotBrain
		if brain and brain.target_flag == hill and brain.current_state in [BotBrain.State.NAVIGATE, BotBrain.State.HOLD_ZONE]:
			brain.current_state = BotBrain.State.DECIDE_GOAL
	var hud := gm.get_parent().get_node_or_null("HUD") as HUD if gm.get_parent() else null
	if hud:
		hud.announce("The hill moves", Color(1.0, 0.97, 0.9), 3.0)

# Who stands in the new ring: the area's own list, one physics step after the move
func _resync() -> void:
	_resync_frame = -1
	if hill.area == null:
		return
	for body in hill.area.get_overlapping_bodies():
		hill._on_body_entered(body)

# The worn ground under the middle flag follows the hill (the map's ground shader paints it, MapRoot._tell_the_shaders)
func _paint_apron() -> void:
	var map := gm.get_parent().get_node_or_null("Map") if gm.get_parent() else null
	var ground_mesh := map.get_node_or_null("NavigationRegion3D/Ground/MeshInstance3D") as MeshInstance3D if map else null
	var ground := ground_mesh.get_active_material(0) as ShaderMaterial if ground_mesh else null
	if ground:
		ground.set_shader_parameter("flag_b", Vector2(hill.global_position.x, hill.global_position.z))

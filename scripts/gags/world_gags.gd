class_name WorldGags
extends Node3D
# Lane gags (showpiece pillar 2 "The world joins in", rubric B6): the Cove's own small jokes. Each gag spot of the map
# (MapDef.gag_spots, data/maps/cove.tres) gets one GagPiece by its name's first word:
#   crab_*    crab_pinch   a crab pops out of the sand, runs at the unit's heels and snaps, then digs in again
#   barrel_*  barrel_roll  a barrel bumped or shot tips over, rolls off and waddles back home
#   awning_*  stall_boing  the market stall's canopy boings like a trampoline and its apples hop
#   bell_*    bell_ring    the harbour bell swings and rings when shot, bumped or a KO lands near it
#   buoy_*    buoy_honk    the buoy off the shore honks at whoever comes down to the water
#   chest_*   chest_burst  a tea chest's lid pops off in a burst of tea leaves
#   wash_*    wash_flap    the washing line flaps and a shirt lets go
#   gulls_*   gull_queue   three gulls in a queue hop out of the way one after the other, indignant, and queue again
#   hens_*    hen_scatter  hens burst up in a flurry of feathers and wander back
#   fish_*    fish_leap    a fish leaps out of the water over the shot that splashed near it
# A piece acts when a unit comes within its reach, a shot ends near it or a KO happens near it (GagPiece.TUNE), once a
# cooldown. Pure look: no collision, no unit moved, no group the match reads, no draw from the match's generators,
# no wall clock: a seeded match plays the same with or without them (tests/suites/gags_world.gd, gags_same). Made by
# Wildlife (the Cove's scene) on every peer that draws; a match server makes none.
# THE SIGNAL: `acted(kind, at)` once an act. A piece acts only when a viewer sees it; `fired` counts triggers (once a
# cooldown, seen or not), `seen` the acts (main's ruling 3: only a seen gag counts). A viewer: within
# SEEN_M of the drawing camera and inside its frustum, or within SEEN_M of a living unit that faces it (SEEN_DEG either
# side): each seat of a match is a player with a view (in a bot sim the bots stand for them). `acts_log` keeps [match time, kind, spot, cause, seen].

signal acted(kind: StringName, at: Vector3)

const GROUP := "world_gags"
const KINDS: Array[StringName] = [&"crab_pinch", &"barrel_roll", &"stall_boing", &"bell_ring", &"buoy_honk", &"chest_burst",
	&"wash_flap", &"gull_queue", &"hen_scatter", &"fish_leap"]
const PREFIX := {"crab": &"crab_pinch", "barrel": &"barrel_roll", "awning": &"stall_boing", "bell": &"bell_ring", "buoy": &"buoy_honk",
	"chest": &"chest_burst", "wash": &"wash_flap", "gulls": &"gull_queue", "hens": &"hen_scatter", "fish": &"fish_leap"}
## The units are read this often (physics frames)
const READ_EVERY: int = 6
const LOG_MAX: int = 256
## A gag counts as seen within this range of a viewer (main's ruling 3, 2026-11-27)
const SEEN_M: float = 40.0
## A seat's view: half of its view cone, degrees (the 75-degree camera at 16:9 is 54 degrees either side)
const SEEN_DEG: float = 54.0
const EYE_Y: float = 1.6 # a unit's eye over its feet, for the clear-view ray
static var need_clear := true # false: the old counter (no wall test), for the fail-first run of ruling 12a
const ENV_LAYER: int = 1 # the map's collision layer (project.godot 3d_physics/layer_1 "Environment")

## Off: nothing is made (the checks compare a match with and without them)
static var enabled: bool = true

var seen: Dictionary = {}
var fired: Dictionary = {}
var acts_log: Array = []
var pieces: Array[GagPiece] = []
var _gm: Node = null
var _hooked: Dictionary = {}
var _trig_t: Dictionary = {} # piece -> _time of its last counted trigger
var _frame: int = 0
var _time: float = 0.0

## Makes the node for this map under `parent`, or null (switched off, a server, a map with no gag spots)
static func attach(parent: Node) -> WorldGags:
	if not enabled or parent.get_tree() == null or parent.get_tree().root.has_node(^"NetServer"):
		return null
	var def := MapRegistry.active()
	if def == null or def.gag_spots.is_empty():
		return null
	var node := WorldGags.new()
	node.name = "WorldGags"
	for spot: MapSpot in def.gag_spots:
		var kind := kind_of(spot.name)
		if kind != &"":
			node.pieces.append(GagPiece.make(kind, spot, def.sea_level))
	parent.add_child.call_deferred(node)
	return node

static func kind_of(spot_name: StringName) -> StringName:
	return PREFIX.get(String(spot_name).get_slice("_", 0), &"")

func kinds() -> Array[StringName]:
	var out: Array[StringName] = []
	for p in pieces:
		if not out.has(p.kind):
			out.append(p.kind)
	return out

func _ready() -> void:
	add_to_group(GROUP)
	for k in KINDS:
		seen[k] = 0
		fired[k] = 0
	for p in pieces:
		add_child(p)
	_gm = get_tree().root.find_child("GameManager", true, false)
	if _gm and _gm.has_signal("unit_killed"):
		_gm.connect("unit_killed", _on_killed)

func _physics_process(delta: float) -> void:
	_time += delta
	_frame += 1
	if _frame % READ_EVERY != 0:
		return
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null:
			continue
		for w: WeaponBase in unit.weapons:
			if w and not _hooked.has(w.get_instance_id()):
				_hooked[w.get_instance_id()] = true
				w.shot_resolved.connect(_on_shot)
		if unit.health_component == null or unit.health_component.is_dead:
			continue
		var at := unit.global_position
		for p in pieces:
			if _flat(p.home, at) <= p.tune("unit"):
				_poke(p, at, "unit")

func _process(delta: float) -> void:
	for p in pieces:
		p.tick(delta)

func _on_shot(_from: Vector3, to: Vector3, _normal: Vector3, _surface: int, _blazing: bool) -> void:
	for p in pieces:
		if _flat(p.home, to) <= p.tune("shot") and absf(to.y - p.home.y) < 4.0:
			_poke(p, to, "shot")

func _on_killed(victim: Node, _killer: Node, _head: bool) -> void:
	var v := victim as Node3D
	if v == null:
		return
	for p in pieces:
		if _flat(p.home, v.global_position) <= p.tune("kill"):
			_poke(p, v.global_position, "kill")

## A gag plays to an audience: it acts only when a viewer sees its spot (is_seen); a trigger nobody sees is counted in
## `fired` (once a cooldown) and leaves the piece ready for the next one
func _poke(p: GagPiece, from: Vector3, why: String) -> void:
	if p.since < p.tune("cool"):
		return
	var saw := is_seen(p.view_point(), p.own_rids)
	var first := _time - float(_trig_t.get(p, -INF)) >= p.tune("cool")
	if first:
		_trig_t[p] = _time
	if not saw:
		if first:
			fired[p.kind] = int(fired.get(p.kind, 0)) + 1
		return
	if not p.poke(from):
		return
	if first or not _trig_t.has(p):
		fired[p.kind] = int(fired.get(p.kind, 0)) + 1
	seen[p.kind] = int(seen.get(p.kind, 0)) + 1
	var t: float = float(_gm.get("match_time")) if _gm else _time
	acts_log.append([t, p.kind, p.spot_name, why, saw])
	if acts_log.size() > LOG_MAX:
		acts_log.pop_front()
	acted.emit(p.kind, p.home)

static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## True when a viewer sees `at`: the drawing camera (range and frustum), or a living unit facing it (each seat's view);
## either needs a clear ray past the map's walls (`skip`: the piece's own bodies)
func is_seen(at: Vector3, skip: Array[RID] = []) -> bool:
	return cam_sees(at, skip) or unit_sees(at, skip)

func cam_sees(at: Vector3, skip: Array[RID] = []) -> bool:
	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	return cam != null and cam.is_inside_tree() and cam.global_position.distance_to(at) <= SEEN_M and cam.is_position_in_frustum(at) and _clear(cam.global_position, at, skip)

func unit_sees(at: Vector3, skip: Array[RID] = []) -> bool:
	var cos_max := cos(deg_to_rad(SEEN_DEG))
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.health_component == null or unit.health_component.is_dead:
			continue
		var to := at - unit.global_position
		if to.length() > SEEN_M or to.length() < 0.01:
			continue
		var look := -unit.global_transform.basis.z
		if Vector2(look.x, look.z).normalized().dot(Vector2(to.x, to.z).normalized()) >= cos_max and _clear(unit.global_position + Vector3.UP * EYE_Y, at, skip):
			return true
	return false

## Nothing of the map (layer 1, Environment) between the eye and the piece: a gag behind a wall is not seen (ruling 10)
func _clear(eye: Vector3, at: Vector3, skip: Array[RID] = []) -> bool:
	if not need_clear:
		return true
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	if space == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(eye, at, ENV_LAYER)
	var ex: Array[RID] = []
	ex.append_array(skip)
	ex.append_array(_unseen_walls())
	q.exclude = ex
	return space.intersect_ray(q).is_empty()

## The map's invisible play-area walls (Map/Boundary): they stop units, not eyes, so the seen ray passes them
var _walls: Array[RID] = []
var _walls_read := false
func _unseen_walls() -> Array[RID]:
	if _walls_read:
		return _walls
	_walls_read = true
	var at: Node = self
	while at != null and at.get_node_or_null("Boundary") == null:
		at = at.get_parent()
	if at != null:
		for b in at.get_node("Boundary").find_children("*", "CollisionObject3D", true, false):
			_walls.append((b as CollisionObject3D).get_rid())
		if at.get_node("Boundary") is CollisionObject3D:
			_walls.append((at.get_node("Boundary") as CollisionObject3D).get_rid())
	return _walls

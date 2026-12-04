class_name Breakables
extends Node
# Lane breakable (2026-12-02; N stages + a ruin 2026-12-03, main's destruction spec v1): cover that wears down. One node
# under the map (Map/Breakables), built at map load from the map's list (data/breakables/<map id>.tres, a BreakableList).
# A map with no list gets no node and no cost.
#
#   STAGES   each kind lists its stages (`states`, S0 the map's own prop .. the last one the RUIN). A prop never goes:
#            the ruin stays all match, keeps a low collider and takes no more damage. Forward only, never back.
#   DAMAGE   one cumulative pool a prop (`taken`); a stage is `band` of it (S1 at 1 band, S2 at 2, ...). A blast gives
#            its power in full inside FULL_SHARE of its radius, falling to EDGE_SHARE at the edge (to the nearest point
#            of the prop's box); a round gives band / ROUNDS_A_STAGE x the kind's `bullet` factor (sand soaks rounds),
#            a blunderbuss shot 1 round in all (1 / pellets each). One hit moves a prop ONE stage at most: the pool
#            stops at the next stage's floor. `cause` is what made the last step (a round or a blast): the ruin tells it.
#   BODY     a stage with cover_m 0 keeps the prop's own colliders; else one box of the footprint, cover_m high. The
#            body's layer never changes. A child body of the prop (lane coverline's ShotSkin: the drawn model on
#            layer 1, the prop's own shapes on the walk layer) stands for the prop: a round on it is a round on the
#            prop, and from a stage with cover_m it drops its model's shapes for the same low box. NAVMESH: never touched; the prop always blocks, so the baked hole stays right.
#   SIM      the pool belongs to the sim (the offline match or the server); a net client is told the stage + cause
#            (scripts/world/break_net.gd) and never counts damage itself. No clock, no RNG, no _process.
#   LOOK     `broke` tells the decoration (breakable_fx.gd: sound, dust, pieces, shake); the marks of each hit, a
#            stage's wear and the ruin's scorch are breakable_marks.gd's (client only).

signal broke(index: int, state: int, at: Vector3)

const GROUP := &"breakables"
const LIST_DIR := "res://data/breakables/"
const FX_PATH := "res://scripts/world/breakable_fx.gd"
const MARKS_PATH := "res://scripts/world/breakable_marks.gd"
## What each blast is worth (blast points at its centre): one band, so one stage, for a blast at the foot
const MINE_POWER := 100.0
const MORTAR_POWER := 100.0
const BARREL_POWER := 100.0
## Inside this share of the radius a blast counts in full; at the edge it counts EDGE_SHARE of its power
const FULL_SHARE := 0.5
const EDGE_SHARE := 0.5
## Rounds into a kind with bullet factor 1.0 (wood) that take it one stage on
const ROUNDS_A_STAGE := 80.0
const CAUSE_ROUND := 0
const CAUSE_BLAST := 1
## A bot within this of a prop that changed gives up the cover spot it was walking to (the spot was checked before)
const RETHINK_M := 8.0
## BotBrain.State.TAKE_COVER (by number: naming BotBrain here would tie this file to the whole bot; the suite checks it)
const BOT_TAKE_COVER := 5
## GameManager.NetRole.CLIENT (by number, as above; the suite checks it): a client never counts damage
const NET_CLIENT := 2

## The measure's switch (the 40 matches with it off): false builds nothing
static var enabled: bool = true
## The measure's blast-power levels (tests/measure/breakable_match.gd power=): 1.0 is the shipped value.
static var power_scale: float = 1.0
## The map's node while it lives (a round's hook finds it without a group search)
static var _live: Breakables = null
## Rounds that struck a prop in the sim since the process started (the measure reads it: hook calls in a dense fight)
static var rounds_in: int = 0
## The radius of the blast that last moved a prop (0: a round did): names the tool for the measure
var last_radius: float = 0.0
static var _models: Dictionary = {}

class Prop extends RefCounted:
	var index: int = 0
	var name: StringName
	var kind_id: String = ""
	var kind: Dictionary = {}
	var body: StaticBody3D
	var box: AABB # the colliders' box in the body's own space
	var state: int = 0 # the stage
	var last: int = 0 # the ruin's stage
	var taken: float = 0.0 # the pool of damage taken (sim only)
	var cause: int = CAUSE_ROUND # what made the last step
	var at: Vector3 = Vector3.ZERO # where the hit that set this stage was (BreakNet sends it)
	var shapes: Array[CollisionShape3D] = []
	var hidden: Array[Node3D] = []
	var low: CollisionShape3D = null
	var skins: Array[CollisionObject3D] = [] # child bodies that answer rays for the prop (a shot skin)
	var skin_lows: Array[CollisionShape3D] = [] # each skin's copy of `low`
	var look: MeshInstance3D = null

var props: Array[Prop] = []
var map: Node3D = null
var marks: Node = null # breakable_marks.gd's node (null: no decoration)
var _by_body: Dictionary = {} # a prop body's instance id -> its index
var _gm: Node = null

## Builds the map's breakables (null: the map has no list, or the switch is off). MapRoot calls it after its bake.
static func build(map_root: Node3D) -> Breakables:
	var def: Resource = map_root.get(&"def")
	if not enabled or def == null:
		return null
	var path := LIST_DIR + String(def.get(&"id")) + ".tres"
	if not ResourceLoader.exists(path):
		return null
	var list := load(path) as BreakableList
	if list == null or list.props.is_empty():
		return null
	var node := Breakables.new()
	node.name = "Breakables"
	node.map = map_root
	map_root.add_child(node)
	node.add_to_group(GROUP)
	node._gm = map_root.get_parent().get_node_or_null(^"GameManager") if map_root.get_parent() else null
	for entry: Dictionary in list.props:
		node._add(entry, list.kinds)
	for kind: Dictionary in list.kinds.values(): # every stage's model now: no load in the match, and the cache is full
		for stage: Dictionary in kind.get("states", []): # from the first match on (leak_soak: no static container grows after match 1)
			_model(String(stage.get("model", "")))
	if ResourceLoader.exists(MARKS_PATH):
		node.marks = (load(MARKS_PATH) as GDScript).call(&"attach", node)
	if ResourceLoader.exists(FX_PATH):
		(load(FX_PATH) as GDScript).call(&"attach", node)
	_live = node
	return node

func _exit_tree() -> void:
	if _live == self:
		_live = null

static func of(tree: SceneTree) -> Breakables:
	return tree.get_first_node_in_group(GROUP) as Breakables if tree else null

## A blast in the world: every prop within `radius` of `at` takes its share of `power`. The sim calls it where a
## keg mine, a mortar keg or a blazing barrel goes off (one line each). No map list: nothing happens.
static func blast(tree: SceneTree, at: Vector3, radius: float, power: float) -> void:
	var b := of(tree)
	if b:
		b.take_blast(at, radius, power)

## A round struck `collider` at `at` (WeaponBase.fire_round, one line): `rounds` is 1, or 1 / pellets for a pellet.
## Not a prop, no list, or a net client: nothing. A dictionary look-up and a sum: no search, no allocation.
static func hit(collider: Object, at: Vector3, rounds: float) -> void:
	var b := _live
	if b == null or collider == null:
		return
	var index: int = b._by_body.get(collider.get_instance_id(), -1)
	if index >= 0:
		rounds_in += 1
		var prop := b.props[index]
		b._damage(prop, float(prop.kind.get("band", 100.0)) / ROUNDS_A_STAGE * float(prop.kind.get("bullet", 1.0)) * rounds, at, CAUSE_ROUND, 0.0)

## A round's mark on a prop (WeaponFX, client decoration, one line): breakable_marks.gd finds the prop by the point
static func mark(at: Vector3, normal: Vector3) -> void:
	if _live and _live.marks:
		_live.marks.call(&"mark", at, normal)

func take_blast(at: Vector3, radius: float, power: float) -> void:
	if power <= 0.0 or radius <= 0.0:
		return
	for prop in props:
		if prop.state >= prop.last:
			continue
		var d := distance_to(prop, at)
		if d > radius:
			continue
		var share := 1.0 if d <= radius * FULL_SHARE else lerpf(1.0, EDGE_SHARE, (d - radius * FULL_SHARE) / (radius * (1.0 - FULL_SHARE)))
		_damage(prop, power * power_scale * share, at, CAUSE_BLAST, radius)

## The sim's one way in: the pool grows by `amount`, never past the next stage's floor (one hit, one stage at most)
func _damage(prop: Prop, amount: float, at: Vector3, cause: int, radius: float) -> void:
	if prop.state >= prop.last or amount <= 0.0 or (_gm != null and int(_gm.get(&"net_role")) == NET_CLIENT):
		return
	var band := float(prop.kind.get("band", 100.0))
	prop.taken = minf(prop.taken + amount, (prop.state + 1) * band)
	if prop.taken >= (prop.state + 1) * band:
		last_radius = radius
		set_state(prop.index, prop.state + 1, at, false, cause)

## From `at` to the nearest point of the prop's box (0 inside it)
func distance_to(prop: Prop, at: Vector3) -> float:
	var local := prop.body.global_transform.affine_inverse() * at
	var nearest := local.clamp(prop.box.position, prop.box.end)
	return (prop.body.global_transform * nearest).distance_to(at)

func state_of(prop_name: StringName) -> int:
	for prop in props:
		if prop.name == prop_name:
			return prop.state
	return -1

## The pool of damage prop `prop_name` has taken (-1: no such prop). The sim's number: a client's is its stage's floor.
func taken_of(prop_name: StringName) -> float:
	for prop in props:
		if prop.name == prop_name:
			return prop.taken
	return -1.0

func states() -> PackedByteArray:
	var out := PackedByteArray()
	for prop in props:
		out.append(prop.state)
	return out

func causes() -> PackedByteArray:
	var out := PackedByteArray()
	for prop in props:
		out.append(prop.cause)
	return out

func is_ruin(index: int) -> bool:
	return index >= 0 and index < props.size() and props[index].state >= props[index].last

## Where the hit was that put prop `index` in its stage (ZERO: it is whole)
func last_blast(index: int) -> Vector3:
	return props[index].at if index >= 0 and index < props.size() else Vector3.ZERO

## Puts prop `index` in stage `state` (forward only: a lower or equal one is ignored; above the ruin is the ruin).
## `at` is where the hit was, `cause` what it was. The sim's hits come through here, and so does a client's copy of
## the server's stage.
func set_state(index: int, state: int, at: Vector3 = Vector3.ZERO, quiet: bool = false, cause: int = CAUSE_BLAST) -> void:
	if index < 0 or index >= props.size():
		return
	var prop := props[index]
	state = mini(state, prop.last)
	if state <= prop.state:
		return
	prop.state = state
	prop.taken = maxf(prop.taken, state * float(prop.kind.get("band", 100.0)))
	prop.cause = cause
	prop.at = at
	_shape(prop)
	_dress(prop)
	if marks:
		marks.call(&"staged", prop)
	_tell_bots(prop)
	if not quiet:
		broke.emit(index, state, at)

# ---- building ---------------------------------------------------------------------------

func _add(entry: Dictionary, kinds: Dictionary) -> void:
	var body := map.get_node_or_null(NodePath(String(entry.get("node", "")))) as StaticBody3D
	var kind_id := String(entry.get("kind", ""))
	if body == null or not kinds.has(kind_id):
		push_warning("Breakables: no prop %s or no kind %s on this map" % [entry.get("node", "?"), kind_id])
		return
	var prop := Prop.new()
	prop.index = props.size()
	prop.name = body.name
	prop.kind_id = kind_id
	prop.kind = kinds[kind_id]
	prop.body = body
	var first := true
	for node in body.find_children("*", "CollisionShape3D", true, false):
		var cs := node as CollisionShape3D
		if cs.get_parent() is CollisionObject3D and cs.get_parent() != body:
			continue # a child body's shape (a shot skin's trimesh) is not the prop's own collider
		var local := _shape_box(cs.shape)
		if cs.shape == null or local.size == Vector3.ZERO:
			continue
		prop.shapes.append(cs)
		var in_body := (body.global_transform.affine_inverse() * cs.global_transform) * local
		prop.box = in_body if first else prop.box.merge(in_body)
		first = false
	if first:
		push_warning("Breakables: %s has no collider" % body.name)
		return
	for child in body.get_children():
		if child is CollisionObject3D:
			prop.skins.append(child as CollisionObject3D)
			_by_body[child.get_instance_id()] = prop.index
		elif child is Node3D and not child is CollisionShape3D and not child is NavigationObstacle3D:
			prop.hidden.append(child as Node3D)
	prop.last = maxi((prop.kind.get("states", []) as Array).size() - 1, 1)
	_by_body[body.get_instance_id()] = prop.index
	props.append(prop)

static func _shape_box(shape: Shape3D) -> AABB:
	if shape is BoxShape3D:
		var size := (shape as BoxShape3D).size
		return AABB(-size * 0.5, size)
	if shape is ConvexPolygonShape3D:
		var points := (shape as ConvexPolygonShape3D).points
		if points.is_empty():
			return AABB()
		var box := AABB(points[0], Vector3.ZERO)
		for p in points:
			box = box.expand(p)
		return box
	if shape is CylinderShape3D:
		var c := shape as CylinderShape3D
		return AABB(Vector3(-c.radius, -c.height * 0.5, -c.radius), Vector3(c.radius * 2.0, c.height, c.radius * 2.0))
	return AABB()

# ---- a stage's body and look ------------------------------------------------------------

## The stage's entry in the kind's list: {model: a path ("" keeps the prop's own look), cover_m: the collider's
## height (0 keeps the prop's own colliders), wear: how many marks of wear the prop's own look gets}
func stage_of(prop: Prop) -> Dictionary:
	var stages: Array = prop.kind.get("states", [])
	return stages[prop.state] if prop.state < stages.size() else {}

func _cover_m(prop: Prop) -> float:
	return minf(float(stage_of(prop).get("cover_m", 0.0)), prop.box.size.y)

func _shape(prop: Prop) -> void:
	var cover := _cover_m(prop)
	for cs in prop.shapes:
		cs.disabled = cover > 0.0
	if cover <= 0.0:
		if prop.low:
			prop.low.disabled = true
		_shape_skins(prop, cover)
		return
	if prop.low == null:
		prop.low = CollisionShape3D.new()
		prop.low.name = "BreakLow"
		prop.low.shape = BoxShape3D.new()
		prop.body.add_child(prop.low)
	(prop.low.shape as BoxShape3D).size = Vector3(prop.box.size.x, cover, prop.box.size.z)
	prop.low.position = Vector3(prop.box.get_center().x, prop.box.position.y + cover * 0.5, prop.box.get_center().z)
	prop.low.disabled = false
	_shape_skins(prop, cover)

## The prop's child bodies follow the stage: their own shapes at cover_m 0, else one copy of the low box
func _shape_skins(prop: Prop, cover: float) -> void:
	for i in prop.skins.size():
		var skin := prop.skins[i]
		if cover > 0.0 and i >= prop.skin_lows.size(): # made at the first stage that needs it, like `low`
			var copy := CollisionShape3D.new()
			copy.name = "BreakLow"
			copy.shape = BoxShape3D.new()
			skin.add_child(copy)
			prop.skin_lows.append(copy)
		var low: CollisionShape3D = prop.skin_lows[i] if i < prop.skin_lows.size() else null
		for node in skin.get_children():
			if node is CollisionShape3D and node != low:
				(node as CollisionShape3D).disabled = cover > 0.0
		if low:
			low.disabled = cover <= 0.0
			if cover > 0.0:
				(low.shape as BoxShape3D).size = (prop.low.shape as BoxShape3D).size
				low.transform = skin.transform.affine_inverse() * prop.low.transform

func _dress(prop: Prop) -> void:
	var path := String(stage_of(prop).get("model", ""))
	for node in prop.hidden:
		node.visible = path == ""
	if path == "":
		if prop.look:
			prop.look.visible = false
		return
	if prop.look == null:
		prop.look = MeshInstance3D.new()
		prop.look.name = "BreakLook"
		prop.body.add_child(prop.look)
	prop.look.visible = true
	var foot := Vector3(prop.box.get_center().x, prop.box.position.y, prop.box.get_center().z)
	var model := _model(path)
	if not model.is_empty():
		prop.look.mesh = model.mesh
		prop.look.material_override = model.material
		prop.look.transform = Transform3D(Basis.IDENTITY, foot) * (model.xform as Transform3D)
		return
	# no model for this stage yet: a plain box of the stage's height, in the kind's colour
	var height := maxf(_cover_m(prop), 0.16)
	var plain := BoxMesh.new()
	plain.size = Vector3(prop.box.size.x, height, prop.box.size.z)
	prop.look.mesh = plain
	prop.look.material_override = ToonKit.flat(Color(0.55, 0.4, 0.24) if String(prop.kind.get("stuff", "wood")) == "wood" else Color(0.7, 0.66, 0.56))
	prop.look.transform = Transform3D(Basis.IDENTITY, foot + Vector3(0.0, height * 0.5, 0.0))

## A state's model (tools/world_kit/breakables.py: one mesh, one material): its mesh, the toon version of its
## material and where the mesh sits in its file. Empty: no such file, the plain box stands in.
static func _model(path: String) -> Dictionary:
	if _models.has(path):
		return _models[path]
	var out := {}
	var scene := load(path) as PackedScene if path != "" and ResourceLoader.exists(path) else null
	if scene:
		var root := scene.instantiate() as Node3D
		for node in root.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi.mesh == null:
				continue
			var source := mi.get_active_material(0) as BaseMaterial3D
			var xform := mi.transform
			var up := mi.get_parent()
			while up != root and up is Node3D:
				xform = (up as Node3D).transform * xform
				up = up.get_parent()
			out = {"mesh": mi.mesh, "material": ToonKit.from_material(source) if source else null, "xform": xform}
			break
		root.free()
	_models[path] = out
	return out

# ---- bots -------------------------------------------------------------------------------

## A bot on its way to a cover spot near the prop decides again: the spot was checked against the prop as it was.
## (Sight, fire and the next cover search read the colliders, so they are right by themselves.)
func _tell_bots(prop: Prop) -> void:
	var centre := prop.body.global_transform * prop.box.get_center()
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as Node3D
		if unit == null or unit.global_position.distance_to(centre) > RETHINK_M:
			continue
		var brain := unit.get_node_or_null("BotBrain")
		if brain and brain.get(&"current_state") == BOT_TAKE_COVER:
			brain.set(&"_cover_timer", 0.0) # BotBrain._execute_take_cover then decides again on its next tick

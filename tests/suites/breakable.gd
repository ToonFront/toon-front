extends "res://tests/lib/test_case.gd"
# Lane breakable (2026-12-02; N stages, rounds and a ruin 2026-12-03, main's destruction spec v1): cover that wears
# down on the Cove (scripts/world/breakables.gd; data/breakables/cove.tres). Every check drives the game's own hits (a
# weapon's fire_round, a keg mine's blow(), a mortar keg's burst, a blazing barrel on a wall) and reads the world (a
# round's ray, a walking body, a navmesh path), so it runs, and fails, on a tree with no breakables at all. The file
# names no lane class by its class_name for the same reason.

const COVER := "Map/NavigationRegion3D/Cover/"
const CRATE := "ZoneCrateNorthWest" # rounds, the one-stage clamp, then the ruin by a blast
const CRATE_TWIN := "ZoneCrateNorthEast" # the mortar's, then the bots'
const CRATE_WORN := "ZoneCrateSouthWest" # worn to a ruin by rounds alone
const WALL := "HillApproachWallWest" # the barrel's, then the worn wall's heights
const SACKS := "DistrictSandbagsWest" # sand soaks rounds; the marks
const WALL_FAR := "HilltopWallWest" # stone soaks rounds
const NO_LIST_MAP := &"lighthouse"
const WHOLE := 0
const DAMAGED := 1 # S1
const RUIN := 4 # the Cove's kinds have 5 stages
const MARKS := "res://scripts/world/breakable_marks.gd"
const FX := "res://scripts/world/breakable_fx.gd"
const ROUND_HP := 1.25 # 100 a stage / 80 rounds, wood

var smg: WeaponBase = null
var shooter: BaseCharacter = null
var target: BaseCharacter = null

func run() -> void:
	timeout_sec = 400.0
	base_bodies()
	_headless_too(true)
	await boot(11)
	await freeze_ai()
	var units := characters()
	shooter = team_units(BaseCharacter.Team.BLUE)[0]
	target = team_units(BaseCharacter.Team.RED)[0]
	for u: BaseCharacter in units:
		if u != shooter and u != target:
			place(u, Vector3(0.0, 40.0, 70.0 + units.find(u) * 2.0)) # out of every blast and ray
	await frames(2)
	smg = shooter.current_weapon
	_list()
	await _no_cost()
	await _rounds_wear()
	await _soak_and_marks()
	await _chain()
	await _worn_ruin()
	await _other_blasts()
	await _worn_heights()
	await _bots()
	await _leak()
	_looks()
	await unboot()
	_headless_too(false)
	await _same_again()
	await _no_list()

func _headless_too(on: bool) -> void:
	for path in [MARKS, FX]:
		if ResourceLoader.exists(path):
			(load(path) as GDScript).set(&"headless_too", on)

func _b() -> Node:
	return main_node.get_node_or_null("Map/Breakables") if main_node else null

func _prop(prop_name: String) -> StaticBody3D:
	return main_node.get_node_or_null(COVER + prop_name) as StaticBody3D

func _state(prop_name: String) -> int:
	var b := _b()
	return int(b.call(&"state_of", StringName(prop_name))) if b else -1

func _states() -> String:
	var b := _b()
	return str(Array(b.call(&"states"))) if b else "no Map/Breakables"

## The prop's foot on the side `yaw_dir` points away from (a keg laid against it)
func _foot(prop_name: String, off: Vector3 = Vector3.ZERO) -> Vector3:
	var p := _prop(prop_name).global_position + off
	return Vector3(p.x, MapRegistry.active().height(p.x, p.z), p.z)

func _mine(at: Vector3) -> void:
	var keg := KegMine.place(main_node, at, BaseCharacter.Team.BLUE, null)
	keg.blow()
	await frames(2)

## A round from the shooter's gun height at `from` toward `at`: what it struck
func _round(from: Vector3, at: Vector3) -> Dictionary:
	place(shooter, from, rad_to_deg(yaw_towards(from, at)))
	await frames(2)
	var origin := from + Vector3(0.0, 1.3, 0.0)
	target.health_component.current_hp = target.health_component.max_hp
	return smg.fire_round(origin, (at - origin).normalized(), false, shooter)

## Walks a body from `from` straight at `to` for `seconds`; how near it came (flat metres)
func _walk(body: BaseCharacter, from: Vector3, to: Vector3, seconds: float) -> float:
	place(body, from, rad_to_deg(yaw_towards(from, to)))
	await frames(2)
	for i in roundi(seconds * 60.0):
		var d := to - body.global_position
		d.y = 0.0
		if d.length() < 0.3:
			break
		body.step_movement(d.normalized() * BaseCharacter.RUN_SPEED, TICK)
		await physics_frame
	var left := to - body.global_position
	left.y = 0.0
	return left.length()

func _nav_path_m(from: Vector3, to: Vector3) -> float:
	var nav_map := get_root().get_world_3d().navigation_map
	var path := NavigationServer3D.map_get_path(nav_map, from, to, true)
	var total := 0.0
	for i in range(1, path.size()):
		total += Vector2(path[i].x - path[i - 1].x, path[i].z - path[i - 1].z).length()
	if path.size() < 2 or Vector2(path[-1].x - to.x, path[-1].z - to.z).length() > 0.6:
		return INF
	return total

func _taken(prop_name: String) -> float:
	var b := _b()
	return float(b.call(&"taken_of", StringName(prop_name))) if b and b.has_method(&"taken_of") else -1.0

func _prop_rec(prop_name: String) -> RefCounted:
	var b := _b()
	if b:
		for prop: RefCounted in b.get(&"props"):
			if String(prop.get(&"name")) == prop_name:
				return prop
	return null

## The prop's collider box centre in the world
func _centre(prop_name: String) -> Vector3:
	var prop := _prop_rec(prop_name)
	var body := _prop(prop_name)
	return body.global_transform * (prop.get(&"box") as AABB).get_center() if prop else body.global_position + Vector3(0.0, 0.6, 0.0)

## Where a shooter stands `m` out from the prop's long side (its own +z), on the ground
func _out(prop_name: String, m: float) -> Vector3:
	var body := _prop(prop_name)
	var out := body.global_basis.z
	out.y = 0.0
	var at := body.global_position + out.normalized() * m
	at.y = MapRegistry.active().height(at.x, at.z)
	return at

## `n` rounds (WeaponBase.fire_round, the game's own) from `from` at the prop's box centre; how many struck it
func _rounds_into(prop_name: String, n: int, from: Vector3, gun: WeaponBase = null) -> int:
	gun = gun if gun else smg
	var at := _centre(prop_name)
	place(shooter, from, rad_to_deg(yaw_towards(from, at)))
	await frames(2)
	var origin := from + Vector3(0.0, 1.3, 0.0)
	var struck := 0
	for i in n:
		var result := gun.fire_round(origin, (at - origin).normalized(), false, shooter)
		struck += int(_on_prop(prop_name, result.get("position", Vector3.INF)))
	return struck

func _on_prop(prop_name: String, at: Vector3) -> bool:
	var prop := _prop_rec(prop_name)
	var body := _prop(prop_name)
	var box: AABB = prop.get(&"box") if prop else AABB(Vector3(-0.8, 0.0, -0.8), Vector3(1.6, 1.6, 1.6))
	return box.grow(0.12).has_point(body.global_transform.affine_inverse() * at)

# ---- the list ---------------------------------------------------------------------------

func _list() -> void:
	var b := _b()
	var names: Array = []
	var pairs := 0
	if b:
		var props: Array = b.get(&"props")
		for prop in props:
			var at: Vector3 = (prop.body as Node3D).global_position
			var flag_m := INF
			for cp in get_nodes_in_group("capture_points"):
				flag_m = minf(flag_m, Vector2(at.x - (cp as Node3D).global_position.x, at.z - (cp as Node3D).global_position.z).length())
			names.append("%s %s (%.1f, %.1f) %.1f m from a flag" % [prop.name, prop.kind_id, at.x, at.z, flag_m])
			for other in props:
				var o: Vector3 = (other.body as Node3D).global_position
				if other != prop and other.kind_id == prop.kind_id and absf(o.x + at.x) < 0.1 and absf(o.z - at.z) < 0.1:
					pairs += 1
	check("the Cove's list builds 6 to 10 props, every one with its mirror twin of the same kind",
		b != null and names.size() >= 6 and names.size() <= 10 and pairs == names.size(),
		"%d props, %d with a twin: %s" % [names.size(), pairs, ", ".join(names) if b else "no Map/Breakables node"])

func _no_cost() -> void:
	var b := _b()
	var t0 := Time.get_ticks_usec()
	if b:
		for i in 10000:
			b.call(&"take_blast", Vector3(0.0, 60.0, 0.0), 3.0, 100.0) # a blast no prop is near
	var us := (Time.get_ticks_usec() - t0) / 10000.0
	check("with nothing breaking the system runs no code a tick (no process callbacks); a blast near no prop is cheap",
		b != null and not b.is_processing() and not b.is_physics_processing() and us < 50.0 and _states().count("0") >= 6,
		("%d props, process %s, physics process %s, %.2f us a far blast (10 000 of them), states %s" % [(b.get(&"props") as Array).size(), b.is_processing(), b.is_physics_processing(), us, _states()]) if b else "no Map/Breakables node")
	metric("far_blast_us", us)
	# the server's side of the carriage (BreakNet.server_events runs once a snapshot, 20 a second), all props whole
	var net: GDScript = load("res://scripts/world/break_net.gd") if ResourceLoader.exists("res://scripts/world/break_net.gd") else null
	var sent := -1
	t0 = Time.get_ticks_usec()
	if net and b:
		sent = 0
		for i in 10000:
			sent += (net.call(&"server_events", self, i, i + 9) as Array).size()
	var snap_us := (Time.get_ticks_usec() - t0) / 10000.0
	check("online, all props whole: the server's snapshot hook sends nothing and costs under 20 us a snapshot",
		sent == 0 and snap_us < 20.0,
		("%d events in 10 000 snapshots, %.2f us a snapshot = %.4f ms a second at 20 snapshots" % [sent, snap_us, snap_us * 20.0 / 1000.0]) if net else "no res://scripts/world/break_net.gd")
	metric("snapshot_hook_us", snap_us)
	# a round's hook (WeaponBase.fire_round -> Breakables.hit): a dense fight puts hundreds a second into cover
	var body := _prop(WALL_FAR)
	var hook := b != null and b.has_method(&"hit")
	var before := _taken(WALL_FAR)
	t0 = Time.get_ticks_usec()
	if hook:
		for i in 10000:
			b.call(&"hit", body, body.global_position, 0.0001) # a sliver of a round: the look-up and the sum, no stage step
	var hit_us := (Time.get_ticks_usec() - t0) / 10000.0
	var miss_t0 := Time.get_ticks_usec()
	if hook:
		for i in 10000:
			b.call(&"hit", self, Vector3.ZERO, 1.0) # a round into the world, not a prop
	var miss_us := (Time.get_ticks_usec() - miss_t0) / 10000.0
	check("a round's hook costs under 10 us on a prop and on the world (a dictionary look-up and a sum)",
		hook and hit_us < 10.0 and miss_us < 10.0 and _taken(WALL_FAR) > before,
		("%.2f us a round on a prop, %.2f us on the world (10 000 each); the wall's pool %.4f -> %.4f" % [hit_us, miss_us, before, _taken(WALL_FAR)]) if hook else "no Breakables.hit")
	metric("round_hook_us", hit_us)
	if hook: # the slivers back out, so the wall's rounds below count from 0
		_prop_rec(WALL_FAR).set(&"taken", 0.0)

# ---- rounds -----------------------------------------------------------------------------

## The crate takes 79 rounds whole and goes one stage with the 80th; a net client's rounds count nothing
func _rounds_wear() -> void:
	var c := _prop(CRATE).global_position
	var west := Vector3(c.x - 3.0, 0.0, c.z)
	west.y = MapRegistry.active().height(west.x, west.z)
	var trace: Array = []
	var struck := await _rounds_into(CRATE, 79, west)
	trace.append([_state(CRATE), _taken(CRATE)])
	struck += await _rounds_into(CRATE, 1, west)
	trace.append([_state(CRATE), _taken(CRATE)])
	# the same rounds in a client's match: the stage is the server's to send, a client counts no damage
	var b := _b()
	var role := int(gm.net_role)
	gm.net_role = GameManager.NetRole.CLIENT
	var client_struck := await _rounds_into(CRATE_TWIN, 100, _out(CRATE_TWIN, 3.0))
	gm.net_role = role
	var client := [_state(CRATE_TWIN), _taken(CRATE_TWIN)]
	check("rounds wear a prop down: 79 into the crate leave it whole, the 80th takes it one stage; a net client's 100 count nothing",
		struck == 80 and trace == [[WHOLE, 79 * ROUND_HP], [DAMAGED, 80 * ROUND_HP]] and client_struck == 100 and client == [WHOLE, 0.0]
			and b != null and int(b.get(&"NET_CLIENT")) == GameManager.NetRole.CLIENT,
		"%d of 80 rounds struck; [stage, pool] after 79 and 80: %s (wanted %s); client: %d rounds struck the twin, [stage, pool] %s" % [
			struck, trace, [[WHOLE, 79 * ROUND_HP], [DAMAGED, 80 * ROUND_HP]], client_struck, client])
	# a blunderbuss shot: 8 pellets point-blank into the crate count one round in all
	var blunder := load("res://data/weapons/blunderbuss.tres") as Resource
	var own := smg.stats
	var before := _taken(CRATE)
	place(shooter, west, rad_to_deg(yaw_towards(west, _centre(CRATE))))
	await frames(2)
	smg.stats = blunder
	var shot: Dictionary = ArmsRules.fire_pellets(smg, west + Vector3(0.0, 1.3, 0.0), (_centre(CRATE) - west - Vector3(0.0, 1.3, 0.0)).normalized(), false, shooter)
	smg.stats = own
	check("a blunderbuss shot counts one round in all, however many of its %d pellets strike (1 / pellets each)" % int(blunder.get(&"pellets")),
		_on_prop(CRATE, shot.get("position", Vector3.INF)) and is_equal_approx(_taken(CRATE) - before, ROUND_HP),
		"the crate's pool %.4f -> %.4f (+%.4f, wanted +%.4f); the shot struck %s" % [before, _taken(CRATE), _taken(CRATE) - before, ROUND_HP, "the crate" if _on_prop(CRATE, shot.get("position", Vector3.INF)) else "elsewhere"])
	if _prop_rec(CRATE): # the blunderbuss round back out, so the chain below counts from 80 rounds
		_prop_rec(CRATE).set(&"taken", 80 * ROUND_HP)

## Sand and stone soak rounds; each round leaves a mark (at most 24 a prop) that a stage step clears
func _soak_and_marks() -> void:
	var sacks := await _rounds_into(SACKS, 80, _out(SACKS, 4.0))
	var stone := await _rounds_into(WALL_FAR, 80, _out(WALL_FAR, 4.0))
	var want_sacks := sacks * ROUND_HP * 0.5
	var want_stone := stone * ROUND_HP * 0.7
	check("sand and stone soak rounds: 80 into the sandbags count half a wood round each, 80 into a stone wall 0.7 (sack 0.5, stone 0.7)",
		sacks >= 70 and stone >= 70 and is_equal_approx(_taken(SACKS), want_sacks) and is_equal_approx(_taken(WALL_FAR), want_stone)
			and _state(SACKS) == WHOLE and _state(WALL_FAR) == WHOLE,
		"sandbags: %d struck, pool %.3f (wanted %.3f), stage %d; wall: %d struck, pool %.3f (wanted %.3f), stage %d" % [
			sacks, _taken(SACKS), want_sacks, _state(SACKS), stone, _taken(WALL_FAR), want_stone, _state(WALL_FAR)])
	var b := _b()
	var marks: Node = b.get_node_or_null("BreakableMarks") if b else null
	var index := int(_prop_rec(SACKS).get(&"index")) if _prop_rec(SACKS) else -1
	var full := int(marks.call(&"marks_on", index)) if marks else -1
	await _mine(_foot(SACKS, Vector3(0.0, 0.0, 0.0)) + _prop(SACKS).global_basis.z * 2.6)
	var after := int(marks.call(&"marks_on", index)) if marks else -1
	var wear := _prop(SACKS).get_node_or_null("BreakWear") as MultiMeshInstance3D
	check("every round on a prop leaves a mark (client decoration), at most 24 a prop; a stage step clears them and shows the stage's wear",
		full == 24 and _state(SACKS) == DAMAGED and after == 0 and wear != null and wear.multimesh.visible_instance_count == 12,
		"marks on the sandbags after %d rounds: %d; a keg: stage %d, marks %d, wear marks %d" % [sacks, full, _state(SACKS), after, wear.multimesh.visible_instance_count if wear else -1])

# ---- the stages and the ruin -------------------------------------------------------------

func _chain() -> void:
	var crate := _prop(CRATE)
	var c := crate.global_position
	var west := Vector3(c.x - 8.0, 0.0, c.z)
	var east := Vector3(c.x + 4.0, 0.0, c.z)
	west.y = MapRegistry.active().height(west.x, west.z)
	east.y = MapRegistry.active().height(east.x, east.z)
	place(target, east, 0.0)
	await frames(2)
	var chest := body_point(target)
	var nav_whole := _nav_path_m(west, east)
	var straight := Vector2(east.x - west.x, east.z - west.z).length()
	var layer := crate.collision_layer
	var whole_round := await _round(west, chest)
	var whole_walk := await _walk(shooter, west, east + Vector3(-1.5, 0.0, 0.0), 2.5)
	# the crate is at S1 (80 rounds, and the round above): rounds to one short of S2, then a blast ten times a keg at its foot
	var trace: Array = [_state(CRATE)]
	var short := int(ceil((2.0 * 100.0 - _taken(CRATE)) / ROUND_HP)) - 1
	await _rounds_into(CRATE, short, Vector3(c.x - 3.0, west.y, c.z))
	trace.append(_state(CRATE))
	var short_pool := _taken(CRATE)
	place(target, Vector3(0.0, 40.0, 60.0)) # out of the kegs' reach: it stands behind the ruin below
	var b := _b()
	if b:
		b.call(&"take_blast", _foot(CRATE, Vector3(-1.0, 0.0, 0.0)), 3.0, 1000.0)
	trace.append(_state(CRATE))
	await _mine(_foot(CRATE, Vector3(-1.0, 0.0, 0.0)))
	trace.append(_state(CRATE))
	check("one hit never moves a prop two stages: one round short of S2 and then a blast ten times a keg give S2, not S3",
		trace == [DAMAGED, DAMAGED, 2, 3], "%d rounds took the pool to %.2f (S2 at 200); the crate's stages %s, wanted %s (pool now %.2f)" % [short, short_pool, trace, [DAMAGED, DAMAGED, 2, 3], _taken(CRATE)])
	await _mine(_foot(CRATE, Vector3(-1.0, 0.0, 0.0))) # the ruin
	var ruin := [_state(CRATE), _taken(CRATE)]
	await _mine(_foot(CRATE, Vector3(-1.0, 0.0, 0.0)))
	await _rounds_into(CRATE, 100, Vector3(c.x - 3.0, west.y, c.z))
	var after := [_state(CRATE), _taken(CRATE)]
	check("the last stage is a ruin that stays: a keg and 100 rounds more change nothing",
		ruin[0] == RUIN and after == ruin, "after the 5th step [stage, pool] %s; after a keg and 100 rounds %s (the ruin is stage %d)" % [ruin, after, RUIN])
	place(target, east, 0.0)
	await frames(3)
	var low := crate.get_node_or_null("BreakLow") as CollisionShape3D
	var low_m := (low.shape as BoxShape3D).size.y if low and low.shape is BoxShape3D and not low.disabled else 0.0
	var ruin_round := await _round(west, chest)
	place(shooter, west, rad_to_deg(yaw_towards(west, east)))
	await frames(2)
	var shin := smg.fire_round(west + Vector3(0.0, 0.15, 0.0), Vector3(1.0, 0.0, 0.0), false, shooter)
	check("a prop is never removed: the ruin keeps a box collider under 0.5 m on the body's own layer, it stops a round at the shin and lets one at the chest over",
		crate.collision_layer == layer and low_m > 0.1 and low_m < 0.5 and _on_prop(CRATE, shin.get("position", Vector3.INF)) and ruin_round.target == target
			and whole_round.target != target and whole_walk > 2.0,
		"whole: the round struck %s, the walker ended %.2f m short; ruin: layer %d (was %d), collider %.2f m high, a shin round struck %s, a chest round %s" % [
			_what(whole_round), whole_walk, crate.collision_layer, layer, low_m, "the ruin" if _on_prop(CRATE, shin.get("position", Vector3.INF)) else "past it", _what(ruin_round)])
	var nav_ruin := _nav_path_m(west, east)
	check("the navmesh stays as baked at every stage: a path through the ruin's place still goes round it, no fill, no re-bake",
		absf(nav_ruin - nav_whole) < 0.05 and nav_whole > straight + 0.3 and main_node.find_children("Fill*", "NavigationRegion3D", true, false).is_empty(),
		"%.1f m straight through the crate: the path was %.2f m whole, %.2f m at the ruin; %d fill regions" % [straight, nav_whole, nav_ruin, main_node.find_children("Fill*", "NavigationRegion3D", true, false).size()])

## A crate worn to a ruin by rounds alone, beside the blasted one: the ruin tells its cause
func _worn_ruin() -> void:
	var from := _out(CRATE_WORN, 3.0)
	var steps: Array = []
	for i in 4:
		await _rounds_into(CRATE_WORN, 80, from)
		steps.append(_state(CRATE_WORN))
	var blasted := _prop(CRATE)
	var worn := _prop(CRATE_WORN)
	var b := _b()
	var causes := str(Array(b.call(&"causes"))) if b and b.has_method(&"causes") else "none"
	check("the ruin tells its cause: the blasted crate has a scorch patch and a debris fan, the crate worn down by 320 rounds neither",
		steps == [1, 2, 3, RUIN] and blasted.get_node_or_null("BreakScorch") != null and blasted.get_node_or_null("BreakFan") != null
			and worn.get_node_or_null("BreakScorch") == null and worn.get_node_or_null("BreakFan") == null,
		"the worn crate's stages each 80 rounds %s; blasted: scorch %s, fan %s; worn: scorch %s, fan %s; causes %s" % [steps,
			blasted.get_node_or_null("BreakScorch") != null, blasted.get_node_or_null("BreakFan") != null,
			worn.get_node_or_null("BreakScorch") != null, worn.get_node_or_null("BreakFan") != null, causes])

func _what(result: Dictionary) -> String:
	if result.target == target:
		return "the unit behind"
	return "the world at (%.1f, %.1f, %.1f)" % [result.position.x, result.position.y, result.position.z] if result.hit else "nothing"

func _other_blasts() -> void:
	# the mortar: a keg bursts at the twin crate's foot
	var keg := ArmsKeg.new()
	keg.stats = load("res://data/weapons/keg_mortar.tres")
	keg.attacker = shooter
	keg.side_team = shooter.team
	keg.to = _foot(CRATE_TWIN, Vector3(1.0, 0.0, 0.0))
	keg.from = keg.to + Vector3(0.0, 6.0, 0.0)
	keg.flight = 0.2
	keg.manual = true
	main_node.add_child(keg)
	keg.advance(0.25)
	await frames(2)
	ArmsKeg.manual = false
	check("the mortar's keg breaks cover: one burst at the twin crate's foot", _state(CRATE_TWIN) == DAMAGED,
		"%s is in state %d, wanted %d" % [CRATE_TWIN, _state(CRATE_TWIN), DAMAGED])
	# the barrel: rolled at the wall's long side from 5 m
	var wall := _prop(WALL)
	var out := wall.global_basis.z
	out.y = 0.0
	out = out.normalized()
	var from := wall.global_position + out * 5.0
	from.y = MapRegistry.active().height(from.x, from.z)
	place(shooter, from, rad_to_deg(yaw_towards(from, wall.global_position)))
	await frames(2)
	var barrel := BlazingBarrel.roll(shooter, -out)
	for i in 90:
		await physics_frame
		if not is_instance_valid(barrel):
			break
	await frames(2)
	check("the blazing barrel breaks cover: rolled into the low wall", _state(WALL) == DAMAGED,
		"%s is in state %d, wanted %d (the barrel %s)" % [WALL, _state(WALL), DAMAGED, "stopped" if not is_instance_valid(barrel) else "is still rolling"])

## The wall (S1 by the barrel) two kegs on, at S3 (0.7 m): a level round from 10 m at the torso of a unit 1.6 m behind it
func _worn_heights() -> void:
	var wall := _prop(WALL)
	place(target, Vector3(0.0, 40.0, 60.0)) # out of the kegs' reach
	for i in 2:
		await _mine(_foot(WALL) + wall.global_basis.z * 1.2)
	var out := wall.global_basis.z
	out.y = 0.0
	out = out.normalized()
	var behind := wall.global_position - out * 1.6
	var front := wall.global_position + out * 10.0
	behind.y = MapRegistry.active().height(behind.x, behind.z)
	front.y = MapRegistry.active().height(front.x, front.z)
	place(target, behind, rad_to_deg(yaw_towards(behind, front)))
	await frames(3)
	var stand_at := body_point(target)
	var standing := await _round(front, stand_at)
	for i in 24:
		Moves.step(target, Vector3.ZERO, TICK, false, true)
		await physics_frame
	await frames(2)
	var crouch_at := body_point(target)
	var crouched := await _round(front, crouch_at)
	var brain := brain_of(target)
	var seen := brain._sight_clear(front + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0), behind + Vector3(0.0, BotCrouch.CROUCHED_CHEST_TOP, 0.0))
	check("a worn-down wall (S3, 0.7 m) covers a crouched unit and not a standing one (a level round from 10 m at the torso; the bots' own chest ray)",
		_state(WALL) == 3 and target.crouching and standing.target == target and crouched.target != target and not seen,
		"state %d; standing (torso at %.2f m): the round struck %s; crouched (torso at %.2f m): %s; a bot's eye sees the crouched chest top: %s" % [
			_state(WALL), stand_at.y - behind.y, _what(standing), crouch_at.y - behind.y, _what(crouched), seen])
	for i in 24:
		Moves.step(target, Vector3.ZERO, TICK, false, false)
		await physics_frame

func _bots() -> void:
	var b := _b()
	var brain := brain_of(target)
	var twin := _prop(CRATE_TWIN)
	place(target, _foot(CRATE_TWIN, Vector3(2.0, 0.0, 0.0)))
	for i in 2: # the twin is at S1 (the mortar): S3 first
		await _mine(_foot(CRATE_TWIN, Vector3(-1.0, 0.0, 0.0)))
	brain.current_state = BotBrain.State.TAKE_COVER
	brain._cover_timer = 3.0
	await _mine(_foot(CRATE_TWIN, Vector3(-1.0, 0.0, 0.0)))
	var eye := twin.global_position + Vector3(-6.0, 0.6, 0.0)
	var spot := twin.global_position + Vector3(2.0, -0.1, 0.0)
	check("a bot walking to cover behind a prop that steps to its ruin gives the spot up, and its sight ray passes over the ruin",
		b != null and int(b.get(&"BOT_TAKE_COVER")) == BotBrain.State.TAKE_COVER and _state(CRATE_TWIN) == RUIN and brain._cover_timer == 0.0 and brain._sight_clear(eye, spot),
		"stage %d, the bot's cover timer %.1f s (0: it decides again on its next tick), sight over the ruin clear: %s" % [_state(CRATE_TWIN), brain._cover_timer, brain._sight_clear(eye, spot)])
	brain.current_state = BotBrain.State.DECIDE_GOAL

# ---- the decoration ---------------------------------------------------------------------

func _leak() -> void:
	var fx: GDScript = load("res://scripts/world/breakable_fx.gd") if ResourceLoader.exists("res://scripts/world/breakable_fx.gd") else null
	if fx:
		fx.set(&"headless_too", true)
	var wall_twin := "HillApproachWallEast"
	await sim_seconds(3.6) # the pieces of the steps before are gone
	var before := get_node_count()
	var before_ids := {}
	for n in root.find_children("*", "", true, false):
		before_ids[n.get_instance_id()] = String(n.name)
	await _mine(_foot(wall_twin, Vector3(0.0, 0.0, 1.0)))
	await frames(3)
	var peak := get_node_count()
	var kept := 0 # the stage's own collider, look and wear stay
	for n in _prop(wall_twin).get_children():
		kept += int(String(n.name).begins_with("Break"))
	var fx_node: Node = _b().get_node_or_null("BreakableFx") if _b() else null
	var pieces := int(fx_node.call(&"pieces_alive")) if fx_node else -1
	var audio := fx_node.find_child("BreakAudio", true, false) as AudioStreamPlayer3D if fx_node else null
	check("a break throws 4 to 8 pieces and plays the stuff's sound in 3D on the World bus",
		pieces >= 4 and pieces <= 8 and audio != null and audio.bus == &"World" and audio.stream != null and audio.stream.resource_path.ends_with("break_stone.wav"),
		"pieces %d; sound %s on bus %s" % [pieces, audio.stream.resource_path if audio and audio.stream else "none", audio.bus if audio else &"none"])
	var kill: Dictionary = (load("res://scripts/kill_marker.gd") as GDScript).get_script_constant_map()
	var kill_db := SoundCues.loudness_db(kill["SOUND"]) + float(kill["SOUND_DB"])
	var levels := ""
	var loudest := -INF
	for stuff in ["wood", "stone", "sack"]:
		var level := float(fx.call(&"level_db", stuff)) if fx else INF
		loudest = maxf(loudest, level)
		levels += "%s %.1f  " % [stuff, level]
	check("every break sound plays 3 dB or more under the kill sound (loudest 50 ms, RMS, with each player's volume)",
		fx != null and loudest <= kill_db - 3.0, "kill %.1f dB; breaks: %s" % [kill_db, levels])
	await sim_seconds(3.6)
	var after := get_node_count()
	var came: Array = []
	var went := before_ids.duplicate()
	for n in root.find_children("*", "", true, false):
		if not went.erase(n.get_instance_id()):
			came.append(String(n.name))
	if fx:
		fx.set(&"headless_too", false)
	check("a break's pieces, dust and sound are freed within 3.6 s (no node is left that was not there before, but for the stage's own Break* nodes)",
		_state(wall_twin) == DAMAGED and peak - before - kept >= 5 and came.size() == kept and came.all(func(n: String) -> bool: return n.begins_with("Break")),
		"state %d; nodes before %d, 3 frames after the break %d (%d of them the state's own), 3.6 s later %d (new %s, gone %s)" % [_state(wall_twin), before, peak, kept, after, came.slice(0, 8), went.values().slice(0, 8)])

## Every prop past S0 wears its stage: a stage with a model shows one mesh of one surface in a toon material, its top
## as high as the stage's collider (within 0.12 m); S1 keeps the prop's own look with the kind's `wear` marks on it.
## The props the checks above moved, then one untouched prop of each kind stepped through every stage.
const LOOK_WALK := ["ZoneCrateSouthEast", "HilltopWallEast", "DistrictSandbagsEast"]

func _looks() -> void:
	var seen := 0
	var wrong := ""
	var told := ""
	var b := _b()
	var props: Array = b.get(&"props") if b else []
	for prop: RefCounted in props:
		if int(prop.get(&"state")) == WHOLE or String(prop.get(&"name")) in LOOK_WALK:
			continue
		seen += 1
		var said := _look_of(prop)
		told += said[1]
		wrong += "" if said[0] else "%s s%d " % [prop.get(&"name"), int(prop.get(&"state"))]
	for prop: RefCounted in props:
		if not String(prop.get(&"name")) in LOOK_WALK:
			continue
		for stage in range(int(prop.get(&"state")) + 1, int(prop.get(&"last")) + 1):
			b.call(&"set_state", int(prop.get(&"index")), stage, Vector3.ZERO, true, 1)
			seen += 1
			var said := _look_of(prop)
			told += said[1]
			wrong += "" if said[0] else "%s s%d " % [prop.get(&"name"), stage]
	check("every prop past S0 wears its stage: a stage's model (one mesh, one toon material, as high as its collider), S1 the prop's own look with its wear",
		seen >= 12 and wrong == "", "%d stages seen, wrong: [%s]; %s" % [seen, wrong, told])

## [ok, what was seen] for the prop's look in its stage
func _look_of(prop: RefCounted) -> Array:
	var state := int(prop.get(&"state"))
	var body := prop.get(&"body") as Node
	var stage: Dictionary = _b().call(&"stage_of", prop) if _b().has_method(&"stage_of") else {}
	var look := body.get_node_or_null("BreakLook") as MeshInstance3D
	if String(stage.get("model", "")) == "":
		var wear := body.get_node_or_null("BreakWear") as MultiMeshInstance3D
		var own := 0
		for child in prop.get(&"hidden"):
			own += int((child as Node3D).visible)
		var count := wear.multimesh.visible_instance_count if wear else -1
		return [own > 0 and (look == null or not look.visible) and count == int(stage.get("wear", -2)),
			"%s s%d own look %d nodes, wear %d (wanted %d)  " % [prop.get(&"name"), state, own, count, int(stage.get("wear", -2))]]
	var mesh := look.mesh as ArrayMesh if look and look.visible else null
	var top := (look.transform * mesh.get_aabb()).end.y - (prop.get(&"box") as AABB).position.y if mesh else -1.0
	var cover := float(stage.get("cover_m", -9.0))
	return [mesh != null and mesh.get_surface_count() == 1 and look.material_override is ShaderMaterial and absf(top - cover) <= 0.12,
		"%s s%d %s top %.2f m (cover %.2f, %d tris)  " % [prop.get(&"name"), state, String(stage.get("model", "")).get_file(), top, cover,
			mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size() / 3 if mesh else 0]]

# ---- the same script again --------------------------------------------------------------

## Kegs at a prop's foot (name, kegs), then rounds by the game's hook (name, rounds): the same in every run
const SCRIPT_BLASTS := [["ZoneCrateSouthWest", 1], ["ZoneCrateSouthEast", 2], ["HillApproachWallWest", 1], ["HilltopWallWest", 4], ["HilltopWallEast", 1]]
const SCRIPT_ROUNDS := [["DistrictSandbagsWest", 160]]
## Props: crates NW NE SW SE, walls HilltopW HilltopE ApproachW ApproachE, sandbags W E
const SCRIPT_WANT := "[0, 0, 1, 2, 4, 1, 1, 0, 1, 0]"
const SCRIPT_CAUSES := "[0, 0, 1, 1, 1, 1, 1, 0, 0, 0]"

func _causes() -> String:
	var b := _b()
	return str(Array(b.call(&"causes"))) if b and b.has_method(&"causes") else "no causes()"

func _run_script() -> String:
	for step: Array in SCRIPT_BLASTS:
		for i in int(step[1]):
			await _mine(_foot(step[0], Vector3(0.0, 0.0, 1.2)))
	var b := _b()
	for step: Array in SCRIPT_ROUNDS:
		var body := _prop(step[0])
		for i in int(step[1]):
			if b and b.has_method(&"hit"):
				b.call(&"hit", body, body.global_position + Vector3(0.0, 0.5, 0.0), 1.0)
	await frames(2)
	return _states()

func _same_again() -> void:
	var runs: Array = []
	var server_causes := ""
	for part in ["offline", "offline again", "server"]:
		var server: NetServer = null
		if part == "server": # a server's sim in this process (as tests/suites/net_cheat.gd boots one)
			paused = false
			seed(11)
			main_node = load(MAIN_SCENE).instantiate()
			(main_node.get_node("GameManager") as GameManager).net_role = GameManager.NetRole.SERVER
			root.add_child(main_node)
			gm = main_node.get_node("GameManager")
			await frames(3)
			server = NetServer.new({"port": Ports.at(24680), "max_fps": 0, "bots": "idle", "immortal": "1", "stats_log": 0})
			root.add_child(server)
			server.bind_match(main_node)
			await frames(3)
		else:
			await boot(11)
			await freeze_ai()
		var mode := str(gm.net_role)
		runs.append([part, mode, await _run_script(), _causes()])
		if server:
			server_causes = _causes()
			_wire_change = _wire_events(1000, 1)
			_wire_repeat = _wire_events(1001, 60)
		if server:
			server.queue_free()
			Engine.max_fps = 0
			await frames(3)
		await unboot()
	check("the same kegs and rounds give the same stages and causes in the offline match, a second one and a server's sim (a ruin, a worn sandbag)",
		runs[0][2] == SCRIPT_WANT and runs[1][2] == SCRIPT_WANT and runs[2][2] == SCRIPT_WANT and runs[2][1] != runs[0][1]
			and runs[0][3] == SCRIPT_CAUSES and runs[1][3] == SCRIPT_CAUSES and runs[2][3] == SCRIPT_CAUSES,
		"%s (mode %s): %s causes %s; %s: %s %s; %s (mode %s): %s %s; wanted %s causes %s" % [runs[0][0], runs[0][1], runs[0][2], runs[0][3],
			runs[1][0], runs[1][2], runs[1][3], runs[2][0], runs[2][1], runs[2][2], runs[2][3], SCRIPT_WANT, SCRIPT_CAUSES])
	await _online(runs[2][2], server_causes)

# ---- online: the server's states reach a client ----------------------------------------------

var _wire_change: Array = [] # the events of the snapshot after the hits
var _wire_repeat: Array = [] # the events of the 60 snapshots after it (a late joiner sees only these)

## What RoleNet.server_events gives for the breakables over `snaps` snapshots, each through the wire's own packing
## (put_event, get_event). A tree whose RoleNet sends nothing for them gives [].
func _wire_events(tick_from: int, snaps: int) -> Array:
	var out: Array = []
	var net: GDScript = load("res://scripts/world/break_net.gd") if ResourceLoader.exists("res://scripts/world/break_net.gd") else null
	if net and tick_from == 1000:
		net.set(&"_told", PackedByteArray()) # the in-process server told its (no) clients already: tell again
	var seats := characters()
	for i in snaps:
		for pair: Array in RoleNet.server_events(seats, tick_from + i, 8):
			var e: Dictionary = pair[1]
			if int(e.type) != RoleNet.EV_PLACE or int(e.get("kind", -1)) != 10:
				continue
			var buf := StreamPeerBuffer.new()
			RoleNet.put_event(buf, e)
			buf.seek(0)
			var back := {"type": RoleNet.EV_PLACE, "snap": i}
			RoleNet.get_event(buf, back)
			out.append(back)
	return out

## A client's match (all whole) takes the server's events as a snapshot gives them (RoleNet.on_event)
func _client(events: Array, twice: bool) -> Array:
	await boot(11)
	await freeze_ai()
	var played := [0]
	if _b():
		_b().connect(&"broke", func(_i: int, _s: int, _at: Vector3) -> void: played[0] += 1)
	for round in (2 if twice else 1):
		for e: Dictionary in events:
			RoleNet.on_event({}, e)
	await frames(2)
	var out := [_states(), played[0], _causes()]
	await unboot()
	return out

## The code a yaw carries (BreakNet: stage | cause << 3 | quiet << 4, in steps of TAU / 64; named by value, see the top)
static func _code(yaw: float) -> int:
	return posmod(roundi(yaw / (TAU / 64.0)), 64)

func _online(server_states: String, server_causes: String) -> void:
	var broken := 0
	for s in JSON.parse_string(server_states) if server_states.begins_with("[") else []:
		broken += int(int(s) > 0)
	var live: Array = await _client(_wire_change, true)
	check("online: a client gets every stage and its cause in the snapshot after it (EV_PLACE kind 10, through the wire's packing), plays it once, and a copy changes nothing",
		broken == 6 and _wire_change.size() == broken and live[0] == server_states and live[1] == broken and live[2] == server_causes and server_causes == SCRIPT_CAUSES,
		"server %s causes %s; %d events; client %s causes %s, %d steps played (the events were given twice)" % [server_states, server_causes, _wire_change.size(), live[0], live[2], live[1]])
	var quiet := 0
	for e: Dictionary in _wire_repeat:
		quiet += int(_code(float(e.yaw)) & 16 != 0)
	var need := -1 # the snapshot by which every prop past S0 was repeated once
	var got := {}
	for e: Dictionary in _wire_repeat:
		got[int(e.unit)] = true
		if got.size() == broken and need < 0:
			need = int(e.snap) + 1
	var late: Array = await _client(_wire_repeat, false)
	check("online: a late joiner has every stage and cause within 60 snapshots from the repeats alone, with no decoration",
		not _wire_repeat.is_empty() and late[0] == server_states and late[2] == server_causes and server_causes == SCRIPT_CAUSES and late[1] == 0 and quiet == _wire_repeat.size() and need > 0 and need <= 60,
		"server %s; %d repeats in 60 snapshots (%d quiet), all %d props past S0 by snapshot %d; late client %s causes %s, %d steps played" % [server_states, _wire_repeat.size(), quiet, broken, need, late[0], late[2], late[1]])

func _no_list() -> void:
	var cove_has := false
	await boot(11)
	cove_has = _b() != null
	var cove_nodes := get_nodes_in_group(&"breakables").size()
	await unboot()
	MapRegistry.select(NO_LIST_MAP)
	await boot(11)
	var other := _b()
	var other_nodes := get_nodes_in_group(&"breakables").size()
	var found := main_node.find_children("Break*", "", true, false).size() + main_node.find_children("Fill*", "NavigationRegion3D", true, false).size()
	await unboot()
	MapRegistry.reset()
	check("only a map with a list builds breakables: the Cove has them, %s has no node of them" % NO_LIST_MAP,
		cove_has and cove_nodes == 1 and other == null and other_nodes == 0 and found == 0,
		"the Cove: %d Breakables node; %s: %d, and %d Break*/Fill* nodes" % [cove_nodes, NO_LIST_MAP, other_nodes, found])

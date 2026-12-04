extends "res://tests/lib/test_case.gd"
# Lane coverline, main's ruling C-2: what the shot skins cost the physics. Each map is loaded with the skins off (the
# old one-layer world) and on, in one process, arms interleaved, ROUNDS times (the spread is the noise):
#   ray     the cost of one layer-1 ray (a shot's ray 2, a bot's sight line, the camera arm): REPS rays between random
#           standing-height points of the play area, the same points in both arms
#   step    the cost of one physics step with WALKERS capsules sliding about the map on the unit mask (the walk layer
#           with skins on): the broadphase now holds a second body per piece
# Desktop headless numbers; the web build is single-threaded wasm, so read them as a ratio, not as web milliseconds.
#   godot --headless --fixed-fps 60 --path . --script tests/measure/skin_cost.gd [-- maps=cove reps=20000 rounds=3]

const WALKERS: int = 10

func run() -> void:
	timeout_sec = 900.0
	var wanted := str(arg("maps", ""))
	var reps := int(arg("reps", 20000))
	var rounds := int(arg("rounds", 3))
	for id: StringName in MapRegistry.all_ids():
		if wanted != "" and not (String(id) in wanted.split(",")):
			continue
		var def := MapRegistry.get_def(id)
		var ray := {false: [], true: []}
		var step := {false: [], true: []}
		var bodies := {}
		for r in rounds:
			for skin: bool in [false, true]:
				var got := await _measure(def, skin, reps, 20261203 + r)
				ray[skin].append(got.ray_us)
				step[skin].append(got.step_us)
				bodies[skin] = got.bodies
		var r0 := mean(ray[false])
		var r1 := mean(ray[true])
		var s0 := mean(step[false])
		var s1 := mean(step[true])
		print("COST %s: ray %.3f -> %.3f us (x%.2f; rounds %s | %s) | step %.1f -> %.1f us (x%.2f; rounds %s | %s) | bodies %d -> %d" % [
			id, r0, r1, r1 / maxf(r0, 0.001), _list(ray[false]), _list(ray[true]), s0, s1, s1 / maxf(s0, 0.001), _list(step[false]), _list(step[true]), bodies[false], bodies[true]])
		metric("skin_ray_ratio_%s" % id, r1 / maxf(r0, 0.001))
		metric("skin_step_ratio_%s" % id, s1 / maxf(s0, 0.001))
	MapRegistry.reset()
	ShotSkin.enabled = true
	check("the skin cost measure ran", true, "")

func _list(values: Array) -> String:
	return ", ".join(values.map(func(v: float) -> String: return "%.2f" % v))

func _measure(def: MapDef, skin: bool, reps: int, seed_value: int) -> Dictionary:
	ShotSkin.enabled = skin
	var map := (load(def.scene) as PackedScene).instantiate() as Node3D
	root.add_child(map)
	await physics_frame
	await physics_frame
	var space := map.get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var pts: Array[Vector3] = []
	for i in reps * 2:
		var x := rng.randf_range(-def.play_half_x, def.play_half_x)
		var z := rng.randf_range(def.play_north, def.play_south)
		pts.append(Vector3(x, def.height(x, z) + rng.randf_range(0.5, 2.0), z))
	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = ShotLine.ENV_MASK
	var t0 := Time.get_ticks_usec()
	for i in reps:
		query.from = pts[i * 2]
		query.to = pts[i * 2 + 1]
		space.intersect_ray(query)
	var ray_us := float(Time.get_ticks_usec() - t0) / reps
	# walkers: capsules on the unit mask, sliding toward random points
	var walkers: Array[CharacterBody3D] = []
	for i in WALKERS:
		var w := CharacterBody3D.new()
		var shape := CollisionShape3D.new()
		var capsule := CapsuleShape3D.new()
		capsule.radius = 0.4
		capsule.height = 1.8
		shape.shape = capsule
		shape.position.y = 0.9
		w.add_child(shape)
		w.collision_layer = 0
		w.collision_mask = ShotSkin.unit_mask()
		map.add_child(w)
		var at := pts[i]
		w.global_position = Vector3(at.x, def.height(at.x, at.z) + 0.1, at.z)
		walkers.append(w)
	var frames_n := 240
	var spent := 0
	for f in frames_n:
		var s0 := Time.get_ticks_usec()
		for k in walkers.size():
			var w := walkers[k]
			var goal := pts[(k * 37 + f / 60) % pts.size()]
			var dir := Vector3(goal.x - w.global_position.x, 0.0, goal.z - w.global_position.z).normalized()
			w.velocity = dir * 6.5 + Vector3(0.0, -9.8 * 0.1, 0.0)
			w.move_and_slide()
		spent += Time.get_ticks_usec() - s0
		await physics_frame
	var bodies := map.find_children("*", "CollisionObject3D", true, false).size()
	map.free()
	await physics_frame
	return {"ray_us": ray_us, "step_us": float(spent) / frames_n, "bodies": bodies}

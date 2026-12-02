extends "res://tests/lib/test_case.gd"
# Lane lamps: the light rules that need no GPU. The blast/muzzle pool (ToonFX: never more than LIGHTS alive, a muzzle
# never takes a blast's slot, a blast is off again after its beat), the lanterns (spots come from the kit pieces' glow
# faces, at most Lanterns.CAP alive, nearest the camera first, a slow small flicker, off at noon, on at dusk), the flare's
# one light, the per-object light count against the project's limit, and the sun's toon_diffuse untouched.
# The lane's classes are loaded by path, so the base build prints a FAIL line per check instead of a parse error.
# The look of the light (Lab L at 3 m and 10 m, team colours, the KO gold) is the GPU check tests/suites/lamps_look.*.

const LOOK := "res://scripts/lamps/lamp_look.gd"
const LANTERNS := "res://scripts/lamps/lanterns.gd"
## sha256 of toon_diffuse() in shaders/toon_light.gdshaderinc on the base build (5663257): the sun's path stays bit-identical
const SUN_HASH := "0191ee0fc89038e84557bcc50c8a992fe622c2c90e1a70f7764cb16eb3258504"
const LIGHT_SHADERS := ["res://shaders/toon.gdshader", "res://shaders/ground.gdshader", "res://shaders/wildlife.gdshader"]

func run() -> void:
	timeout_sec = 300.0
	_shaders()
	var look: GDScript = load(LOOK) if ResourceLoader.exists(LOOK) else null
	check("LampLook exists (%s)" % LOOK, look != null)
	_pool(look)
	_lanterns(look)
	_flare(look)
	_limit(look)
	await _match()

func _shaders() -> void:
	var inc := FileAccess.get_file_as_string("res://shaders/toon_light.gdshaderinc")
	var i := inc.find("vec3 toon_diffuse(")
	var j := inc.find("\n}", i) + 2
	var h := inc.substr(i, j - i).sha256_text() if i >= 0 else ""
	check("sun path: toon_diffuse() text equals the base's (sha %s)" % h.left(12), h == SUN_HASH)
	check("toon_light.gdshaderinc has toon_point() for point and spot lights", inc.contains("vec3 toon_point("))
	for path: String in LIGHT_SHADERS:
		var src := FileAccess.get_file_as_string(path)
		var line := ""
		for l in src.split("\n"):
			if l.contains("DIFFUSE_LIGHT +="):
				line = l.strip_edges()
		check("%s light(): directional -> toon_diffuse, else toon_point (%s)" % [path.get_file(), line.left(60)],
			line.begins_with("DIFFUSE_LIGHT += LIGHT_IS_DIRECTIONAL ? toon_diffuse(") and line.contains(": toon_point("))

func _pool(look: GDScript) -> void:
	var fx := ToonFX.new()
	root.add_child(fx)
	if not fx.has_method("blast_light") or look == null:
		check("ToonFX.blast_light exists (the pool lights blasts)", false)
		fx.queue_free()
		return
	var blast: Dictionary = _c(look, "BLAST")
	var muzzle: Dictionary = _c(look, "MUZZLE")
	fx.call("advance_lights", 10.0)
	check("pool: no light alive at rest (%d)" % fx.call("lights_alive"), int(fx.call("lights_alive")) == 0)
	for k in 3:
		fx.call("blast_light", Vector3(k * 2.0, 1.0, 0.0))
	var alive := int(fx.call("lights_alive"))
	check("pool: three blasts at once keep %d alive (cap ToonFX.LIGHTS %d)" % [alive, ToonFX.LIGHTS], alive == ToonFX.LIGHTS)
	fx.call("_light", {}, Vector3(9, 1, 0), Color.WHITE)
	var held: Array = fx.get("_light_blast")
	var ranges: Array = (fx.get("_lights") as Array).map(func(l: OmniLight3D) -> float: return l.omni_range)
	check("pool: a muzzle flash never takes a blast's slot (slots %s, ranges %s)" % [held, ranges],
		held.all(func(b: bool) -> bool: return b) and ranges.all(func(r: float) -> bool: return r > float(muzzle.range)))
	fx.call("advance_lights", float(blast.life) * 0.5)
	var mid: Array = (fx.get("_lights") as Array).map(func(l: OmniLight3D) -> float: return l.light_energy)
	fx.call("advance_lights", float(blast.life) * 0.5 + 0.01)
	alive = int(fx.call("lights_alive"))
	check("pool: blasts off after their beat %.2f s (alive %d; mid-beat energy %s)" % [blast.life, alive, mid], alive == 0)
	fx.call("_light", {}, Vector3(0, 1, 0), Color.WHITE)
	fx.call("blast_light", Vector3(2, 1, 0))
	fx.call("blast_light", Vector3(4, 1, 0))
	held = fx.get("_light_blast")
	check("pool: blasts take the muzzle's slot when the pool is full (slots %s)" % [held], held.all(func(b: bool) -> bool: return b))
	fx.call("advance_lights", 10.0)
	for k in 4: # an SMG burst: a shot every 0.06 s
		fx.call("_light", {}, Vector3(0, 1, k * 0.3), Color.WHITE)
		fx.call("advance_lights", 0.06)
	alive = int(fx.call("lights_alive"))
	check("pool: a fast-firing gun keeps one flash light (alive %d during a burst)" % alive, alive == 1)
	fx.call("advance_lights", 10.0)
	check("muzzle beat (L-M1): %.2f s >= 0.08 s (5 frames at 60 fps; Bloch: a shorter flash looks dimmer), range %.1f m >= 4" % [
		float(muzzle.life), float(muzzle.range)], float(muzzle.life) >= 0.08 and float(muzzle.range) >= 4.0)
	check("pool: blast light is warm, short range %.1f m, toon discs (omni_attenuation 0)" % float(blast.range),
		float(blast.range) <= 8.0 and (fx.get("_lights") as Array).all(func(l: OmniLight3D) -> bool: return l.omni_attenuation == 0.0))
	fx.queue_free()

## A small map of kit pieces: lamp posts at 4, 9, 16 and 30 m from the camera, a hut at 22 m (its lit windows)
func _lanterns(look: GDScript) -> void:
	var cls: GDScript = load(LANTERNS) if ResourceLoader.exists(LANTERNS) else null
	if cls == null or look == null:
		check("Lanterns exists (%s)" % LANTERNS, false)
		return
	var map := Node3D.new()
	root.add_child(map)
	var cam := Camera3D.new()
	map.add_child(cam)
	cam.global_position = Vector3(0, 1.7, 0)
	var dist := [4.0, 9.0, 16.0, 30.0]
	for d: float in dist:
		var post: Node3D = load("res://scenes/kit/lamp_post.tscn").instantiate()
		map.add_child(post)
		post.global_position = Vector3(d, 0, 0)
	var hut: Node3D = load("res://scenes/kit/hut.tscn").instantiate()
	map.add_child(hut)
	hut.global_position = Vector3(0, 0, -22.0)
	var lanterns: Node = cls.call("light_map", map, load("res://data/maps/light/dusk.tres"))
	lanterns.call("advance", 1.0, cam)
	var spots: Array = lanterns.get("spots")
	var on_posts := spots.filter(func(s: Vector3) -> bool: return absf(s.z) < 1.0 and s.x > 2.0)
	var on_hut := spots.filter(func(s: Vector3) -> bool: return s.z < -15.0)
	check("lanterns: spots come from the kit pieces' glow faces (%d spots: %d on 4 lamp posts, %d on the hut; heights %s)" % [
		spots.size(), on_posts.size(), on_hut.size(), on_posts.map(func(s: Vector3) -> float: return snappedf(s.y, 0.1))],
		on_posts.size() >= 4 and on_hut.size() >= 1 and on_posts.all(func(s: Vector3) -> bool: return s.y > 1.5))
	var cap := int(_c(cls, "CAP"))
	var alive := int(lanterns.call("lights_alive"))
	check("lanterns at dusk: %d alive, cap Lanterns.CAP %d" % [alive, cap], alive == mini(cap, spots.size()) and alive > 0 and cap <= 3)
	var lit: Array = []
	for l: OmniLight3D in lanterns.find_children("*", "OmniLight3D", true, false):
		if l.visible:
			lit.append(snappedf(l.global_position.distance_to(cam.global_position), 0.1))
	lit.sort()
	var want: Array = (lanterns.call("nearest", cam.global_position) as Array).map(func(i: int) -> float: return snappedf((spots[i] as Vector3).distance_to(cam.global_position), 0.1))
	var all_d: Array = spots.map(func(s: Vector3) -> float: return snappedf(s.distance_to(cam.global_position), 0.1))
	all_d.sort()
	check("lanterns: the lit ones are the nearest the camera (lit at %s m, nearest %s m, all spots %s m)" % [lit, want, all_d], lit == want and lit == all_d.slice(0, lit.size()))
	var energies: Array[float] = []
	for k in 180:
		lanterns.call("advance", 1.0 / 60.0, cam)
		for l: OmniLight3D in lanterns.find_children("*", "OmniLight3D", true, false):
			if l.visible:
				energies.append(l.light_energy)
				break
	var e0 := float((_c(look, "LANTERN") as Dictionary).energy)
	var lo: float = energies.min() if energies.size() else 0.0
	var hi: float = energies.max() if energies.size() else 0.0
	check("lanterns: slow small flicker over 3 s (energy %.3f..%.3f of %.2f: moves, within 12 %%)" % [lo, hi, e0],
		hi - lo > 0.01 and lo >= e0 * 0.88 and hi <= e0 * 1.12)
	lanterns.call("set_preset", load("res://data/maps/light/noon.tres"))
	lanterns.call("advance", 1.0, cam)
	check("lanterns at noon: off (%d alive)" % lanterns.call("lights_alive"), int(lanterns.call("lights_alive")) == 0)
	map.queue_free()

func _flare(look: GDScript) -> void:
	if look == null:
		check("flare: one light at a time (LampLook.flare_light_free)", false)
		return
	check("flare: a light is free with none alive", bool(look.call("flare_light_free", self)))
	var held := Node.new()
	held.add_to_group(_c(look, "FLARE_GROUP"))
	root.add_child(held)
	check("flare: a second flare gets no light while one is alive", not bool(look.call("flare_light_free", self)))
	held.queue_free()
	var src := FileAccess.get_file_as_string("res://scripts/roles/kit/flare.gd")
	check("flare.gd asks LampLook.flare_light_free before it makes its light", src.contains("LampLook.flare_light_free("))

## Every point light the game can hold at once, plus the sun, against the renderer's per-object limit
func _limit(look: GDScript) -> void:
	var limit := int(ProjectSettings.get_setting("rendering/limits/opengl/max_lights_per_object", 8))
	var cls: GDScript = load(LANTERNS) if ResourceLoader.exists(LANTERNS) else null
	var lanterns_cap := int(_c(cls, "CAP")) if cls else 0
	var worst := 1 + ToonFX.LIGHTS + lanterns_cap + 1 # sun + blast/muzzle pool + lanterns + one flare
	check("per-object lights: at most %d (sun 1 + pool %d + lanterns %d + flare 1) <= project limit %d" % [
		worst, ToonFX.LIGHTS, lanterns_cap, limit], look != null and cls != null and worst <= limit)

## The real hook: a booted match puts the lanterns on the map; the Cove's noon keeps them off
func _match() -> void:
	await boot(7)
	await frames(10)
	var lanterns := get_first_node_in_group(&"lamp_lanterns")
	var level := float(lanterns.get("level")) if lanterns else -1.0
	check("match: map root made the lanterns (%s), noon level %.1f, alive %d" % [
		lanterns.get_path() if lanterns else "none", level, int(lanterns.call("lights_alive")) if lanterns else -1],
		lanterns != null and level == 0.0 and int(lanterns.call("lights_alive")) == 0)
	await unboot()

## A constant of a script loaded by path (null when the script or the constant is missing)
func _c(script: GDScript, key: String) -> Variant:
	return script.get_script_constant_map().get(key) if script else null

extends "res://tools/look_study.gd"
# Lane lamps: the look study's fixed scene (a Marine and a Smuggler on the Cove's sand, near at 2.9 m and at 14 m) with
# a point light placed by the variant. GPU only (gl_compatibility under mutter, like tools/look/shoot.sh); the numbers
# come from tests/suites/lamps_look.py. Run: tests/suites/lamps_look.sh <outdir> <light> <variants.json>
#
# A variant's "lamp" key: {"m": metres from the units' middle toward the camera, "up": height above the ground (1.0),
#   "range", "energy", "color": [r, g, b]} places one OmniLight3D (no shadow) for that shot;
#   {"blast": true, "m": ..., "age": s} fires the game's own blast light (ToonFX.blast_light) instead and shows it
#   `age` seconds after the burst (age past its life: the "after the beat" shot);
#   {"muzzle": true, "m": ..., "age": s} fires the own gun's flash light (ToonFX._light) there;
#   {"lantern": true, "m": ...} places the game's lantern light (LampLook.LANTERN) there instead of the numbers above.
# A variant's top-level "lanterns": true turns the map's own lanterns on under the shot's light preset (Lanterns).

var _lamp: OmniLight3D = null
var _lamp_units_mid := Vector3.ZERO

func stage(view: String) -> void:
	if view == "lamppost":
		await _stage_lamppost()
	else:
		await super.stage(view)
	_lamp_units_mid = (units[0].global_position + units[1].global_position) * 0.5

func apply(v: Dictionary) -> void:
	super.apply(v)
	if v.get("lanterns", false):
		var lanterns: Node = root.get_tree().get_first_node_in_group(&"lamp_lanterns") # by group: the base build has no Lanterns
		if lanterns == null:
			print("LAMP no lanterns on this build: the shot has no lantern light")
		else:
			lanterns.set_preset(load("res://data/maps/light/%s.tres" % str(arg("light", "noon"))))
			lanterns.advance(1.0, cam)
			print("LAMP lanterns level %.2f spots %d alive %d" % [lanterns.level, lanterns.spots.size(), lanterns.lights_alive()])
	if not v.has("lamp"):
		return
	var l: Dictionary = v.lamp
	var toward := cam.global_position - _lamp_units_mid
	toward.y = 0.0
	toward = toward.normalized()
	var at := _lamp_units_mid + toward * float(l.get("m", 3.0))
	at.y = maxf(at.y, ground(at).y) + float(l.get("up", 1.0)) # never under a rise of the sand
	if l.get("muzzle", false): # the game's own gun-flash light (ToonFX._light, the own gun's path); "range"/"energy"/"color" try other numbers
		var mfx := ToonFX.for_tree(root.get_tree())
		mfx.call("_light", FxRecipes.MUZZLE_LIGHT, at, _muzzle_color()) # the base reads its numbers from the layer
		if mfx.has_method("advance_lights"):
			mfx.call("advance_lights", float(l.get("age", 0.0)))
		# overrides AFTER the beat's shaping (advance_lights rewrites range and energy): "energy" is the peak, scaled by the beat
		var peak: float = float(LampLook.MUZZLE.energy) if mfx.has_method("advance_lights") else float(FxRecipes.MUZZLE_LIGHT.energy)
		for ml: OmniLight3D in mfx.get("_lights"):
			if ml.visible and l.has("range"):
				ml.omni_range = float(l.range)
			if ml.visible and l.has("energy"):
				ml.light_energy *= float(l.energy) / peak
			if ml.visible and l.has("color"):
				ml.light_color = Color(l.color[0], l.color[1], l.color[2])
		print("LAMP muzzle at %s, %.1f m from the units' middle, alive %d" % [at, at.distance_to(_lamp_units_mid), mfx.call("lights_alive")])
		return
	if l.get("blast", false):
		var fx := ToonFX.for_tree(root.get_tree())
		if fx == null or not fx.has_method("blast_light"):
			print("LAMP no blast_light on this build: the shot has no light")
			return
		fx.call("blast_light", at)
		fx.call("advance_lights", float(l.get("age", 0.0)))
		for bl: OmniLight3D in fx.get("_lights"): # "energy" (peak, scaled by the beat) and "color" try other numbers
			if bl.visible and l.has("energy"):
				bl.light_energy *= float(l.energy) / float(LampLook.BLAST.energy)
			if bl.visible and l.has("color"):
				bl.light_color = Color(l.color[0], l.color[1], l.color[2])
		return
	_lamp = OmniLight3D.new()
	_lamp.shadow_enabled = false
	_lamp.omni_range = float(l.get("range", 5.0))
	_lamp.light_energy = float(l.get("energy", 1.5))
	var c: Array = l.get("color", [1.0, 0.72, 0.38])
	_lamp.light_color = Color(c[0], c[1], c[2])
	if l.get("lantern", false): # the game's own lantern light (Lanterns), at full level
		_lamp.omni_attenuation = 0.0
		var lantern: Dictionary = load("res://scripts/lamps/lamp_look.gd").get_script_constant_map().LANTERN
		_lamp.omni_range = float(lantern.range)
		_lamp.light_energy = float(lantern.energy)
		_lamp.light_color = lantern.color
	main_node.add_child(_lamp)
	_lamp.global_position = at
	print("LAMP at %s, %.1f m from the units' middle" % [at, at.distance_to(_lamp_units_mid)])

func restore() -> void:
	super.restore()
	if _lamp:
		_lamp.queue_free()
		_lamp = null
	var lanterns: Node = root.get_tree().get_first_node_in_group(&"lamp_lanterns") # by group: the base build has no Lanterns
	if lanterns:
		lanterns.set_preset(null)
	var fx := ToonFX.for_tree(root.get_tree())
	if fx and fx.has_method("advance_lights"):
		fx.call("advance_lights", 10.0)

## View "lamppost" (the LOOK sheet's lanterns): the camera 8 m from the lamp post nearest the look strip, looking at it,
## the two units 2.5 m in front of the post. Use it with the "lanterns" variant.
func _stage_lamppost() -> void:
	paused = false
	var lanterns: Node = root.get_tree().get_first_node_in_group(&"lamp_lanterns") # by group: the base build has no Lanterns
	if lanterns and lanterns.spots.is_empty():
		lanterns.find_spots()
	var best := Vector3.INF
	for s: Vector3 in (lanterns.spots if lanterns else []):
		if s.y - ground(s).y > 2.0 and (best == Vector3.INF or s.distance_to(STRIP) < best.distance_to(STRIP)):
			best = s
	if best == Vector3.INF:
		print("LAMP no lamp post spot: the lamppost view falls back to sun_far")
		await super.stage("sun_far")
		return
	var foot := ground(best)
	var back := STRIP - foot
	back.y = 0.0
	back = back.normalized() if back.length() > 0.1 else Vector3(1, 0, 0)
	var side := back.cross(Vector3.UP).normalized()
	cam.global_position = ground(foot + back * 8.0) + Vector3.UP * 1.8
	cam.look_at(foot + Vector3.UP * 1.2)
	cam.fov = 55.0
	for i in 2:
		var at := ground(foot + back * 2.5 + side * (-0.6 + 1.2 * i))
		units[i].global_position = at
		units[i].rotation.y = yaw_towards(at, cam.global_position)
	prop.global_position = ground(foot + back * 1.0 - side * 2.2)
	print("LAMP lamppost view: post spot %s, camera %s" % [best, cam.global_position])
	await sim_seconds(0.4)
	for u in units:
		u.velocity = Vector3.ZERO
	paused = true
	await frames(3)

## The own gun's flash colour as the game passes it: LampLook's (lane lamps) or, on the base build (no LampLook), the recipe's
func _muzzle_color() -> Color:
	var path := "res://scripts/lamps/lamp_look.gd"
	if ResourceLoader.exists(path):
		return (load(path).get_script_constant_map().get("MUZZLE", {}) as Dictionary).get("color", FxRecipes.MUZZLE_LIGHT.color)
	return FxRecipes.MUZZLE_LIGHT.color

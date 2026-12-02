extends "res://tools/look_study.gd"
# The look study (tools/look_study.gd, same views, same units, same sheets) with the cloud shade as a variant
# (lane sky, 2026-12-01). A variant {"cloud": w} puts the whole view under a cloud's middle at strength w: the global
# samples one texel of the cloud tile everywhere (scale near 0, the offset at the tile's densest texel), so the real
# shader path draws it. A variant without "cloud" is clear sky. The sun stays the preset's own (driver off).
# Run as look_study.gd: --script tools/sky/look_cloud.gd -- out=/abs variants=/abs/v.json light=noon views=sun_far,shade_far

const TINY := 0.000001
var _dense := Vector2.ZERO

func apply(v: Dictionary) -> void:
	var driver := sun.get_node_or_null("SkyDriver")
	if driver:
		driver.set_process(false)
	if _dense == Vector2.ZERO:
		_dense = _densest()
	var w := float(v.get("cloud", 0.0))
	RenderingServer.global_shader_parameter_set(&"sky_cloud", Vector4(_dense.x / TINY, _dense.y / TINY, TINY, w) if w > 0.0 else Vector4.ZERO)
	var rest := v.duplicate()
	rest.erase("cloud")
	super(rest)

func restore() -> void:
	RenderingServer.global_shader_parameter_set(&"sky_cloud", Vector4.ZERO)
	super()

## The UV of the cloud tile's densest texel
func _densest() -> Vector2:
	var tex := SkyDriver.CLOUD_NOISE
	# the same noise the texture holds (its normalisation keeps the densest texel where it is), made now, not on a thread
	var img := tex.noise.get_seamless_image(tex.width, tex.height, false, false, tex.seamless_blend_skirt)
	var best := -1.0
	var at := Vector2i.ZERO
	for y in img.get_height():
		for x in img.get_width():
			var r := img.get_pixel(x, y).r
			if r > best:
				best = r
				at = Vector2i(x, y)
	print("CLOUD densest texel %s value %.3f" % [at, best])
	return (Vector2(at) + Vector2(0.5, 0.5)) / Vector2(img.get_width(), img.get_height())

## The study's fixed strip puts a wall between the camera and the Marine in the dusk shade_far view (the id mask came
## out empty: readable.py printed nan). Keep the view's direction and shift the whole rig (camera, units, prop) sideways
## until a ray from the camera reaches each unit at hip, chest and head height. Prints the shift it took.
func stage(view: String) -> void:
	await super(view)
	var side := cam.global_basis.x
	side.y = 0.0
	side = side.normalized()
	var base_cam := cam.global_position
	var base_units: Array = units.map(func(u): return u.global_position)
	var base_prop := prop.global_position
	for k in [0.0, 2.0, -2.0, 4.0, -4.0, 6.0, -6.0, 8.0, -8.0]:
		var d: Vector3 = side * k
		cam.global_position = ground(base_cam + d) + Vector3.UP * 1.55 if k != 0.0 else base_cam
		for i in units.size():
			units[i].global_position = ground(base_units[i] + d) if k != 0.0 else base_units[i]
		prop.global_position = ground(base_prop + d) if k != 0.0 else base_prop
		await frames(2)
		if _all_seen():
			print("STAGE_VIS %s shift %.1f m: both units seen" % [view, k])
			return
	print("STAGE_VIS %s: no shift within 8 m clears both units" % view)

func _all_seen() -> bool:
	var ex: Array[RID] = []
	for u in units:
		ex.append(u.get_rid())
	for b in prop.find_children("*", "CollisionObject3D", true, false):
		ex.append(b.get_rid())
	var space := root.get_world_3d().direct_space_state
	for u in units:
		for h in [0.5, 1.0, 1.5]:
			var q := PhysicsRayQueryParameters3D.create(cam.global_position, u.global_position + Vector3.UP * h, 0xFFFFFFFF, ex)
			if not space.intersect_ray(q).is_empty():
				return false
	return true

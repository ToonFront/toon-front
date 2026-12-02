class_name WeakView
extends RefCounted
# View-only cuts for the weak laptop class (lane botcost; GAME_DESIGN 14.1, the weak-laptop gate). On the 4x proxy
# the 3D draw costs about 32 ms a frame; this makes it cheaper and changes nothing the simulation reads.
# Only the CHROMEBOOK class gets it: the desktop class keeps its render settings byte for byte, and the phone
# classes stay as they are (desktop-only work, 2026-11-27). Applied once by Main._ready, after the map's light.
#   shadow: no sun shadow. Paired at 4x (2026-11-27): frame work p50 -14 ms (3 of 4 pairs). What did NOT pay, each
#           paired the same way: 2 splits to 60 m with a 2048 atlas and a low soft filter, small props stopping at
#           60 m, a coarser mesh LOD, half the pixels (dpr 0.5). The shadow's cost is the pass, not its size.
# A page query `wv=none|shadow` picks the cuts by hand, for paired measures and look sheets.

## The cuts the weak class gets when the page names none
const KEPT: PackedStringArray = ["shadow", "blob"]

## With the sun's shadow off the web renderer lights the scene in one pass instead of a base pass plus an added
## sun pass, so the same light reads darker and warmer. These lift it back to the shadowed look (bar: the mean
## colour of sunlit sand and planks within 3 % of the shadowed frame). Page knobs wvsun= / wvamb= override them.
const SUN_LIFT := 1.0
const AMBIENT_LIFT := 1.0
## A light from above in the sky's colour that stands in for the sky light the one-pass path drops (0 = none)
const FILL_ENERGY := 1.8
const FILL_COLOR := Color(0.66, 0.82, 0.93)
## The blob under a unit when it casts no shadow
const BLOB_SIZE := 1.2
const BLOB_ALPHA := 0.45

static var _blob_mesh: QuadMesh = null

## The cuts for a device class and a page query
static func cuts_for(kind: DeviceClass.Kind, query: String) -> PackedStringArray:
	if kind != DeviceClass.Kind.CHROMEBOOK:
		return PackedStringArray()
	var v := _knob(query, "wv")
	if v == "":
		return KEPT
	return PackedStringArray() if v == "none" else v.split(",", false)

## A page query value by name ("" when absent)
static func _knob(query: String, key: String) -> String:
	for part in query.trim_prefix("?").split("&", false):
		if part.begins_with(key + "="):
			return part.substr(key.length() + 1)
	return ""

## Applies the cuts for this device to the map (one line in Main._ready)
static func apply(root: Node) -> PackedStringArray:
	var q := str(JavaScriptBridge.eval("location.search", true)) if OS.has_feature("web") else ""
	var cuts := cuts_for(DeviceClass.current, q) if root else PackedStringArray()
	if cuts.has("shadow"):
		var sun_lift := float(_knob(q, "wvsun")) if _knob(q, "wvsun") != "" else SUN_LIFT
		var amb_lift := float(_knob(q, "wvamb")) if _knob(q, "wvamb") != "" else AMBIENT_LIFT
		for sun in root.find_children("*", "DirectionalLight3D", true, false):
			(sun as DirectionalLight3D).shadow_enabled = false
			(sun as DirectionalLight3D).light_energy *= sun_lift
		var fill_e := float(_knob(q, "wvfill")) if _knob(q, "wvfill") != "" else FILL_ENERGY
		if fill_e > 0.0:
			# the sky's light the one-pass path drops, as a light from straight above in the sky's colour
			var fill := DirectionalLight3D.new()
			fill.name = "WeakFill"
			fill.light_color = FILL_COLOR
			fill.light_energy = fill_e
			fill.shadow_enabled = false
			fill.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
			fill.rotation = Vector3(-PI / 2.0, 0.0, 0.0)
			root.add_child(fill)
		var tree_root: Node = root.get_tree().root if root.is_inside_tree() else root
		for we in tree_root.find_children("*", "WorldEnvironment", true, false):
			var env := (we as WorldEnvironment).environment
			if env and amb_lift != 1.0:
				env = env.duplicate()
				env.ambient_light_energy *= amb_lift
				(we as WorldEnvironment).environment = env
			if env:
				print_rich("[weak view] ambient %.2f source %d sun x%.2f" % [env.ambient_light_energy, env.ambient_light_source, sun_lift])
	if cuts.has("blob") and root.is_inside_tree():
		for unit in root.get_tree().root.find_children("*", "BaseCharacter", true, false):
			add_blob(unit)
		root.get_tree().node_added.connect(func(n: Node) -> void:
			if n is BaseCharacter:
				add_blob.call_deferred(n))
	if not cuts.is_empty():
		print_rich("[weak view] %s" % ",".join(cuts))
	return cuts

## A flat dark disc at a unit's feet, drawn without light: the ground contact the sun's shadow gave
static func add_blob(unit: Node) -> void:
	if not is_instance_valid(unit) or unit.has_node("WeakBlob"):
		return
	if _blob_mesh == null:
		var g := Gradient.new()
		g.set_color(0, Color(0, 0, 0, BLOB_ALPHA))
		g.set_color(1, Color(0, 0, 0, 0))
		var tex := GradientTexture2D.new()
		tex.gradient = g
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(0.5, 0.0)
		tex.width = 64
		tex.height = 64
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_texture = tex
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_blob_mesh = QuadMesh.new()
		_blob_mesh.size = Vector2(BLOB_SIZE, BLOB_SIZE)
		_blob_mesh.orientation = PlaneMesh.FACE_Y
		_blob_mesh.material = mat
	var blob := MeshInstance3D.new()
	blob.name = "WeakBlob"
	blob.mesh = _blob_mesh
	blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	blob.position = Vector3(0, 0.04, 0)
	unit.add_child(blob)

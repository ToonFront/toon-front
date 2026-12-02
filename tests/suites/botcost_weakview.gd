extends "res://tests/lib/test_case.gd"
# The weak laptop class's view-only cuts (lane botcost; scripts/botcost/weak_view.gd). Only the CHROMEBOOK class
# gets them; the desktop and phone classes keep their render settings byte for byte. A page query picks the cuts
# by hand for paired measures and look sheets.

func run() -> void:
	var K := DeviceClass.Kind
	check("desktop: no cut", WeakView.cuts_for(K.DESKTOP, "").is_empty())
	check("desktop ignores the query", WeakView.cuts_for(K.DESKTOP, "?wv=shadow").is_empty())
	check("android: no cut", WeakView.cuts_for(K.ANDROID, "").is_empty())
	check("ios: no cut", WeakView.cuts_for(K.IOS, "").is_empty())
	check("chromebook: the kept cuts", WeakView.cuts_for(K.CHROMEBOOK, "?offline=1") == WeakView.KEPT, str(WeakView.cuts_for(K.CHROMEBOOK, "?offline=1")))
	check("wv=none", WeakView.cuts_for(K.CHROMEBOOK, "?perf=steps&wv=none&offline=1").is_empty())
	check("wv=shadow", WeakView.cuts_for(K.CHROMEBOOK, "?wv=shadow&offline=1") == PackedStringArray(["shadow"]))

	# apply() on a small scene: a sun with its shadow
	var scene := Node3D.new()
	root.add_child(scene)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	scene.add_child(sun)
	var was := DeviceClass.current
	DeviceClass.current = K.DESKTOP
	var cuts := WeakView.apply(scene)
	check("desktop apply: nothing changed", cuts.is_empty() and sun.shadow_enabled)
	DeviceClass.current = K.CHROMEBOOK
	cuts = WeakView.apply(scene)
	DeviceClass.current = was
	check("chromebook apply ran the kept cuts", cuts == WeakView.KEPT, str(cuts))
	check("shadow: the sun casts none", not sun.shadow_enabled)
	var fill := scene.get_node_or_null("WeakFill") as DirectionalLight3D
	check("shadow: a sky fill light from above stands in for the dropped sky light", fill != null and not fill.shadow_enabled
		and is_equal_approx(fill.light_energy, WeakView.FILL_ENERGY), str(fill))
	check("a null map is a no-op", WeakView.apply(null).is_empty())
	# blob: one flat unlit disc at a unit's feet, added once
	var unit := Node3D.new()
	scene.add_child(unit)
	WeakView.add_blob(unit)
	WeakView.add_blob(unit)
	var blob := unit.get_node_or_null("WeakBlob") as MeshInstance3D
	check("blob: one disc at the feet", blob != null and unit.get_child_count() == 1 and absf(blob.position.y) < 0.1
		and blob.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, str(unit.get_child_count()))
	check("blob: drawn without light", blob != null and (blob.mesh.surface_get_material(0) as StandardMaterial3D).shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED)
	scene.queue_free()

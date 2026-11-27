extends SceneTree
# The body clips as a web build ships them (feature webbudget): mounts the build's match pack, loads each faction's base
# character, and writes every bone's model-space position at 30 Hz of every clip to a JSON file. Two builds' dumps,
# compared by tools/web/anim_compare.py, give the cost of a change to how the clips are stored, in millimetres.
#
#   godot --headless --main-pack <abs build_web>/index.pck --script <abs>/tools/web/anim_dump.gd -- dir=<abs build_web> out=<abs .json>
#
# Prints "anim_dump: <file> clips=<n> tracks=<n> compressed=<n>": the compressed count shows which storage ran.

const CHARACTERS := ["res://assets/characters/marine/marine.glb", "res://assets/characters/smuggler/smuggler.glb"]
const HZ := 30.0


func _initialize() -> void:
	var dir := ""
	var out := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("dir="):
			dir = a.substr(4)
		elif a.begins_with("out="):
			out = a.substr(4)
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://web_packs.json"))
	var pack_file: String = manifest["packs"]["match"]["file"]
	if not ProjectSettings.load_resource_pack(dir.path_join(pack_file), false):
		push_error("anim_dump: cannot mount %s" % pack_file)
		quit(1)
		return
	var dump := {}
	for path: String in CHARACTERS:
		var scene := (load(path) as PackedScene).instantiate()
		var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var skeleton := scene.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var order: Array[int] = [] # parents before children, whatever the bone indices
		var todo: Array = Array(skeleton.get_parentless_bones())
		while not todo.is_empty():
			var b: int = todo.pop_front()
			order.append(b)
			todo.append_array(Array(skeleton.get_bone_children(b)))
		var clips := {}
		var tracks := 0
		var compressed := 0
		for clip_name in player.get_animation_list():
			var anim := player.get_animation(clip_name)
			var frames: Array = []
			var by_bone := {}
			for t in anim.get_track_count():
				tracks += 1
				if anim.track_is_compressed(t):
					compressed += 1
				var bone := skeleton.find_bone(String(anim.track_get_path(t).get_concatenated_subnames()))
				if bone >= 0:
					if not by_bone.has(bone):
						by_bone[bone] = {}
					by_bone[bone][anim.track_get_type(t)] = t
			var steps := int(floor(anim.length * HZ)) + 1
			for s in steps:
				var time := minf(s / HZ, anim.length)
				var global := {}
				for b in order:
					var local := skeleton.get_bone_rest(b)
					var origin := local.origin
					var basis_q := local.basis.get_rotation_quaternion()
					var scale := local.basis.get_scale()
					var own: Dictionary = by_bone.get(b, {})
					if own.has(Animation.TYPE_POSITION_3D):
						origin = anim.position_track_interpolate(own[Animation.TYPE_POSITION_3D], time)
					if own.has(Animation.TYPE_ROTATION_3D):
						basis_q = anim.rotation_track_interpolate(own[Animation.TYPE_ROTATION_3D], time)
					if own.has(Animation.TYPE_SCALE_3D):
						scale = anim.scale_track_interpolate(own[Animation.TYPE_SCALE_3D], time)
					var pose := Transform3D(Basis(basis_q) * Basis.from_scale(scale), origin)
					var parent := skeleton.get_bone_parent(b)
					global[b] = global[parent] * pose if parent >= 0 else pose
				var row: Array = []
				for b in skeleton.get_bone_count():
					var p: Vector3 = global[b].origin
					row.append_array([snappedf(p.x, 0.00001), snappedf(p.y, 0.00001), snappedf(p.z, 0.00001)])
				frames.append(row)
			clips[String(clip_name)] = frames
		dump[path] = {"bones": skeleton.get_bone_count(), "clips": clips}
		print("anim_dump: %s clips=%d tracks=%d compressed=%d" % [path, clips.size(), tracks, compressed])
		scene.free()
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string(JSON.stringify(dump))
	f.close()
	quit(0)

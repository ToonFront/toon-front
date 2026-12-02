extends "res://tests/lib/test_case.gd"
# Wardrobe evidence (wave 5): what a role's prop does in every pose that tips the body. The 8 role-and-faction figures
# are staged in a row on a lifted floor and put through each pose by the game's own code (Moves.step, KitAbilities,
# HealthComponent -> DeathClips). Each figure has its own camera, so one run films all eight; a headless run writes the
# numbers only. Then the local player stands, runs, aims, rolls in each body in its OWN view (OwnView drops the prop).
#   godot [--headless] --fixed-fps 60 --path . --script tools/wardrobe/pose_film.gd -- out=/abs/dir [tiles=1] [own=0]
#   tiles=1 needs a window: the headless mutter line of tools/snapshot_ownview.gd
# Output: <out>/poses.csv, one row a figure and frame:
#   view,faction,role,pose,frame,up_deg (the prop's up against the world's: 0 upright, 180 on its head),
#   spine_deg (the same for the body it rides), low_m (its lowest point over the floor), top_m (its highest point),
#   head_m (the head bone's height)
#   and <out>/<faction>_<role>_<pose>_<frame>.png (tiles), <out>/own_<faction>_<role>_<state>.png
# PROPS OFF (props=0) films the bodies alone (the proposal's "before props").

const States := preload("res://tests/lib/own_view_states.gd")
const FLOOR := Vector3(0.0, 120.0, 400.0)
const GAP: float = 14.0
const TILE := Vector2i(400, 400)
## pose -> [frames it runs, [the frames a tile is taken at]]
const POSES := {
	"stand": [40, [39]], "run": [40, [30]], "knock_back": [40, [6, 12]], "knock_fwd": [40, [6, 12]],
	"barge": [40, [8, 16]], "roll": [40, [6, 12, 18]], "mantle": [60, [4, 9, 15]], "crouch": [50, [45]],
	"death": [120, [12, 30, 110]], "death_fwd": [120, [12, 30, 110]], "death_l": [120, [12, 30, 110]], "death_r": [120, [12, 30, 110]],
}
const ROLE_IDS: Array[StringName] = [&"boarder", &"lookout", &"cook", &"sapper"]

var _out := ""
var _tiles := false
var _props := true
var _csv: FileAccess = null
var _floor: Node3D = null
var _figs: Array = [] # {unit, faction, role, vp, cam}

func run() -> void:
	timeout_sec = 1700.0
	_out = str(arg("out", ProjectSettings.globalize_path("user://wardrobe")))
	_tiles = str(arg("tiles", "0")) == "1"
	_props = str(arg("props", "1")) == "1"
	DirAccess.make_dir_recursive_absolute(_out)
	_csv = FileAccess.open(_out.path_join("poses.csv"), FileAccess.WRITE)
	_csv.store_line("view,faction,role,pose,frame,up_deg,spine_deg,low_m,top_m,head_m")
	await boot(1)
	await freeze_ai()
	gm.arc.time_cap_seconds = 0.0
	_build_floor()
	for layer in root.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for pose: String in POSES:
		if str(arg("pose", "all")) in ["all", pose]:
			await film(pose)
	if str(arg("own", "1")) == "1":
		await film_own()
	_csv.close()
	await unboot()

func _build_floor() -> void:
	_floor = Node3D.new()
	root.add_child(_floor)
	_box(FLOOR + Vector3(0, -0.5, 0), Vector3(400, 1, 120), Color("e6dcc6"))

func _box(centre: Vector3, size: Vector3, color: Color) -> Node3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var look := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	look.mesh = mesh
	look.material_override = ToonKit.flat(color)
	body.add_child(look)
	_floor.add_child(body)
	body.global_position = centre
	return body

func film(pose: String) -> void:
	var ledges: Array = []
	_figs.clear()
	var i := 0
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for role in ROLE_IDS:
			var at := FLOOR + Vector3((i - 3.5) * GAP, 0.05, 0.0)
			var unit := lone_character(team, at)
			Roles.assign(unit, role)
			if not _props:
				RoleWear.undress(unit)
			var fig := {"unit": unit, "faction": "marine" if team == BaseCharacter.Team.BLUE else "smuggler", "role": role, "at": at}
			if pose == "mantle":
				ledges.append(_box(at + Vector3(0.0, 0.5, -2.0), Vector3(5.0, 1.1, 2.0), Color("7a4a2a")))
			if _tiles:
				var vp := SubViewport.new()
				vp.size = TILE
				vp.world_3d = root.world_3d
				vp.msaa_3d = Viewport.MSAA_4X
				vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
				root.add_child(vp)
				var cam := Camera3D.new()
				cam.fov = 40.0
				vp.add_child(cam)
				cam.current = true
				fig["vp"] = vp
				fig["cam"] = cam
			_figs.append(fig)
			i += 1
	for n in 25: # on the floor, the idle clip on
		for f in _figs:
			(f.unit as BaseCharacter).step_movement(Vector3.ZERO, TICK)
		_aim_cams()
		await physics_frame
	var killers: Array = []
	for f in _figs:
		var unit: BaseCharacter = f.unit
		match pose:
			"knock_back": KitAbilities.knock(unit, Vector3(0, 0, KitAbilities.BARGE_KNOCK))
			"knock_fwd": KitAbilities.knock(unit, Vector3(0, 0, -KitAbilities.BARGE_KNOCK))
			"barge":
				var st := Roles.state(unit)
				var b := KitAbilities.Barge.new()
				b.dir = Vector3(0, 0, -1)
				st.barge = b
				KitFx.mark(unit, &"dash", KitAbilities.BARGE_SECONDS)
			"death", "death_fwd", "death_l", "death_r":
				var side: Vector3 = {"death": Vector3(0, 0, -5), "death_fwd": Vector3(0, 0, 5), "death_r": Vector3(5, 0, 0), "death_l": Vector3(-5, 0, 0)}[pose]
				var killer := Node3D.new()
				root.add_child(killer)
				killer.global_position = unit.global_position + side
				killers.append(killer)
				unit.health_component.take_damage(999.0, false, killer)
	var plan: Array = POSES[pose]
	var ran := 0
	for n in int(plan[0]):
		for f in _figs:
			var unit: BaseCharacter = f.unit
			if unit.health_component.is_dead:
				ran += 1 if unit.visual.animation_player.current_animation == pose else 0
				continue
			var wish := Vector3.ZERO
			if pose in ["run", "roll", "mantle"]:
				wish = Vector3(0, 0, -BaseCharacter.RUN_SPEED)
			Moves.step(unit, wish, TICK, pose == "roll" and n == 0, pose == "crouch")
			var mv := Moves.of(unit)
			match pose:
				"roll": ran += 1 if mv.is_rolling() else 0
				"mantle": ran += 1 if mv.is_mantling() else 0
				"crouch": ran += 1 if unit.crouching else 0
				"knock_back", "knock_fwd": ran += 1 if Roles.state(unit).knock_left > 0.0 else 0
				"barge": ran += 1 if Roles.state(unit).barge != null else 0
				"run": ran += 1 if unit.velocity.length() > 3.0 else 0
				_: ran += 1
		_aim_cams()
		await physics_frame
		for f in _figs:
			measure("other", f.unit, f.faction, f.role, pose, n)
		if _tiles and n in plan[1]:
			await RenderingServer.frame_post_draw
			for f in _figs:
				var img: Image = (f.vp as SubViewport).get_texture().get_image()
				img.save_png(_out.path_join("%s_%s_%s_%03d.png" % [f.faction, f.role, pose, n]))
	check("pose %s: it ran (unit-frames)" % pose, ran > 0, str(ran))
	for f in _figs:
		f.unit.queue_free()
		if f.has("vp"):
			f.vp.queue_free()
	for k in killers + ledges:
		k.queue_free()
	await frames(3)

# A three-quarter front view, the same on every figure: it follows the feet's ground spot, never the tilt
func _aim_cams() -> void:
	for f in _figs:
		if f.has("cam"):
			var feet: Vector3 = f.unit.global_position
			var cam: Camera3D = f.cam
			cam.global_position = feet + Vector3(3.6, 1.9, -3.6)
			cam.look_at(feet + Vector3(0, 1.0, 0))

func measure(view: String, unit: BaseCharacter, faction: String, role: StringName, pose: String, n: int) -> void:
	var sk := RoleWear._skeleton(unit.visual)
	var prefix: String = unit.visual.skin.bone_prefix
	var spine := sk.find_bone(prefix + "Spine2")
	var head := sk.find_bone(prefix + "Head")
	var chest: Transform3D = sk.global_transform * sk.get_bone_global_pose(spine)
	var rest_up: Vector3 = (sk.get_bone_global_rest(spine).basis.orthonormalized().inverse() * Vector3.UP).normalized()
	var spine_deg := rad_to_deg((chest.basis.orthonormalized() * rest_up).angle_to(Vector3.UP))
	var head_m: float = (sk.global_transform * sk.get_bone_global_pose(head)).origin.y
	var feet_y: float = FLOOR.y if view == "other" else States.LIFT.y
	var prop := RoleWear.prop_of(unit)
	if prop == null:
		_csv.store_line("%s,%s,%s,%s,%d,,%.1f,,,%.3f" % [view, faction, role, pose, n, spine_deg, head_m - feet_y])
		return
	var up_deg := rad_to_deg(prop.global_basis.orthonormalized().y.angle_to(Vector3.UP))
	var low := INF
	var top := -INF
	for node in prop.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var key := mi.mesh.get_instance_id()
		if not _verts.has(key):
			var all := PackedVector3Array()
			for s in mi.mesh.get_surface_count():
				all.append_array(mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX])
			_verts[key] = all
		var up_row := mi.global_transform
		for v: Vector3 in _verts[key]:
			var y := (up_row * v).y
			low = minf(low, y)
			top = maxf(top, y)
	_csv.store_line("%s,%s,%s,%s,%d,%.1f,%.1f,%.3f,%.3f,%.3f" % [view, faction, role, pose, n, up_deg, spine_deg, low - feet_y, top - feet_y, head_m - feet_y])

var _verts := {}

# The local player's own camera, as the player sees it: OwnView drops the prop
func film_own() -> void:
	var st := States.new(self)
	st.build_stage()
	if _tiles:
		root.size = Vector2i(1280, 720)
	for team: BaseCharacter.Team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var p: Player = await st.local_player(gm, team)
		for layer in root.find_children("*", "CanvasLayer", true, false):
			(layer as CanvasLayer).visible = false
		var faction := "marine" if team == BaseCharacter.Team.BLUE else "smuggler"
		for role in ROLE_IDS:
			Roles.assign(p, role)
			for state: String in ["stand", "run", "crouch", "ads"]:
				await st.reset(p, "R0", States.LIFT, "own")
				p.camera.make_current()
				match state:
					"run": Input.action_press("move_forward")
					"crouch": Input.action_press(MoveInput.CROUCH)
					"ads": Input.action_press("aim")
				for n in 45:
					await physics_frame
					if n % 5 == 4:
						measure("own", p, faction, role, state, n)
				check("own %s %s %s: it ran" % [faction, role, state], States.ran(p, role, state))
				if _tiles:
					await RenderingServer.frame_post_draw
					root.get_texture().get_image().save_png(_out.path_join("own_%s_%s_%s.png" % [faction, role, state]))
				st.release_all()

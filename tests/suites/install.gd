extends "res://tests/lib/test_case.gd"
# Feature install (2026-11-24): the unused soldier is gone; the boarder of each faction wears its showpiece body on the
# faction's own skeleton (scripts/roles/role_look.gd). The bars, chosen here (the design gives none):
#   soldier      no text file the game, its tests or its build read names the soldier model (the lanes log and the
#                research notes are history and are not scanned); the robot fallback skin still loads its model
#   own body     the boarder's skinned mesh IS the body GLB's mesh (the same resource); every other role keeps the
#                faction body's mesh, and a boarder that becomes a cook gets it back
#   height       the boarder body's rest height within HEIGHT_BAR_M of the faction body's (the pipeline's gate bar);
#                the unit's model height and both hit boxes are equal to a cook's of its faction
#   hit boxes    rest vertices of the trunk (Hips, Spine*) and head (Neck, Head*) stick out of the shared torso box and
#                head sphere no more than FIT_MARGIN_M beyond what the faction body does (trunk p99, head max)
#   clips        every bind of the body resolves to a bone of the faction skeleton and every track of every faction
#                clip resolves on it; skinned on the CPU at each clip's middle frame, the top of the boarder's head
#                chain (Head + Neck weight > 0.5; design note 20:01 2026-11-24) stays within
#                CLIP_TOP_M of the faction body's (a body that does not follow its bones misses by the bone's travel:
#                death drops the head about 1.3 m)
#   restyle      the boarder's surface is ToonKit's material made from the BODY's own albedo (not the faction's), with
#                the unit's team outline on top
#   online       a client that gets the role event (RoleNet.on_event) puts the same body on: no new packet
#   one owner    a death, a respawn and a respawn into another role (next_role) all leave the role's body on
#   faction GLB  (design note, D14) the faction GLB wears the rebaked nc_free body: its POSITION bytes hash to the
#                rigged body's (tests/install_glb.json); the 12 clips that shipped keep their sampler bytes and every
#                node (bones, so seats, grips and muzzles) keeps the base build's rest, exactly (a glTF splice:
#                tools/install/splice_glb.py)
#   new clips    grapnel, spyglass, stew, sandbag and sent_packing are in both faction GLBs; both skins turn hands,
#                forearms and head the same way on each (the clips suite's bar: the old clips' worst + 5 degrees);
#                a role's tool use plays its clip (ToolClips) for at most GESTURE_MAX_S, offline and on a client that
#                gets the placing event; sent_packing has no place to play (the KO hides the body at once)
#   props        (design note, D14) each rebaked prop of tests/install_props.json ships at the old path: its mesh's
#                POSITION bytes hash to the rebake's; the node names and transforms equal the base build's (same names,
#                same scale); each axis of its size is within PROP_SIZE_BAR of the base's (a unit or scale slip moves
#                it by 2x or 100x; the shape itself is the rebake's likeness gate, iou >= 0.93 or main's pick); it loads
#                with a mesh; its PROVENANCE row says plan B (nvdiffrast no) and carries the likeness numbers
# Feature install2 (2026-11-24): every PASS row of the garment manifest (P/build/garment/plain_manifest.json, written to
# tests/install_roles.json by tools/install/roles_install.py) is the plain body of its role in its faction, on the same
# path: the skin names it, RoleLook puts it on. Each such role gets every check the boarder gets (own body, height, hit
# boxes, clips, restyle, online, one owner) against a unit with no role (the faction body); its GLB is the rigged body
# without clips (POSITION sha256 = the row's); every role with no PASS row still wears the faction body, and the skin
# names no body the manifest did not pass.

const ROLE := &"boarder"
const OTHER := &"cook"
const HEIGHT_BAR_M: float = 0.02
const FIT_MARGIN_M: float = 0.02
const CLIP_TOP_M: float = 0.05
const HEAD_BONES: Array[String] = ["Neck", "Head", "HeadTop_End"]
const TRUNK_BONES: Array[String] = ["Hips", "Spine", "Spine1", "Spine2"]
const SOLDIER_NEEDLES: Array[String] = ["characters/soldier", "skin soldier"]
const SCAN_SKIP: Array[String] = [".godot", ".git", ".runs", "node_modules", "build", "build_web", "dist", "lanes", "research"]
const SCAN_SKIP_FILES: Array[String] = ["PROGRESS.md"] # the lane's log: history, moved into the lanes log
const SCAN_EXT: Array[String] = ["gd", "tscn", "tres", "cfg", "sh", "csv", "list", "godot", "md", "json", "py", "mjs"]

const FIXTURE := "res://tests/install_glb.json"
const ROLES_FIXTURE := "res://tests/install_roles.json"
const NEW_CLIPS: Array[String] = ["grapnel", "spyglass", "stew", "sandbag"] # feature clips2: sent_packing dropped (never seen)
## The tool clip each role's use plays (sent_packing: none)
const TOOL_CLIPS := {&"boarder": &"grapnel", &"lookout": &"spyglass", &"cook": &"stew", &"sapper": &"sandbag"}
## A gesture holds the walking clips off: it stays short (cheer, the charm shout's, is 2.9 s)
const GESTURE_MAX_S: float = 3.1
const AGREE_BONES: Array[String] = ["LeftHand", "RightHand", "LeftForeArm", "RightForeArm", "Head"]
const AGREE_OLD: Array[StringName] = [&"idle", &"walk", &"death"]
const AGREE_MARGIN_DEG: float = 5.0
const AGREE_PHASES: int = 8
const PROPS := "res://tests/install_props.json"
const PROP_SIZE_BAR: float = 0.25
const RECORD := "res://assets/PROVENANCE.csv"
const COMPONENT_BYTES := {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
const TYPE_COUNT := {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}

var _scanned := 0
## The role the body checks are on, and the role it turns into for the swap checks (set by body_checks)
var _role: StringName = ROLE
var _other: StringName = OTHER
## tests/install_roles.json: faction tag -> role -> {glb, position, ...}
var _rows := {}
var _refs := {}

func run() -> void:
	timeout_sec = 300.0
	soldier_checks()
	var rfx = JSON.parse_string(FileAccess.get_file_as_string(ROLES_FIXTURE))
	check("the role body fixture %s reads (%s)" % [ROLES_FIXTURE, rfx.get("made_by", "") if rfx is Dictionary else "unreadable"], rfx is Dictionary and rfx.has("rows"))
	_rows = rfx.rows if rfx is Dictionary and rfx.has("rows") else {}
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		var own := own_roles(team)
		for role in own:
			await body_checks(team, role, own[role])
		await faction_body_check(team)
	await client_check()
	var fx = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		glb_checks(team, fx)
		role_glb_checks(team)
	agree_checks()
	await wire_checks()
	prop_checks()
	for ref in _refs.values():
		(ref as Node).free()

# ---- the soldier -------------------------------------------------------------------------------------------------

func soldier_checks() -> void:
	# the source tree (export_presets.cfg, tools/*.sh, PLAY.md are not in run_all's scratch copy)
	var root := OS.get_environment("TOON_FRONT_ROOT")
	root = root if root != "" else ProjectSettings.globalize_path("res://")
	if not FileAccess.file_exists(root.path_join("export_presets.cfg")):
		skip("the soldier is named nowhere", "the source tree is not visible from this run (%s); run it with provenance or names, which make run_all export TOON_FRONT_ROOT" % root)
	else:
		check("the soldier model folder is gone (%s)" % root.path_join("assets/characters/soldier"), not DirAccess.dir_exists_absolute(root.path_join("assets/characters/soldier")))
		var hits := []
		_scan(root, root.path_join("tests/suites/install.gd"), hits)
		check("no script, scene, preset, build list or doc names the soldier model (%d files scanned under %s)" % [_scanned, root], hits.is_empty() and _scanned > 100, str(hits.slice(0, 8)))
	CharacterVisual.forced_skin_path = "res://data/skins/robot.tres"
	var c := lone_character(BaseCharacter.Team.BLUE, Vector3(0.0, 0.0, -40.0))
	CharacterVisual.forced_skin_path = ""
	var visual := c.get_node_or_null("CharacterModel") as CharacterVisual
	var worn := visual.skin.model_path if visual and visual.skin else "none"
	check("the robot fallback skin still works: a unit forced into it wears %s" % worn, worn == (load("res://data/skins/robot.tres") as CharacterSkin).model_path and visual.model != null)
	c.free()

func _scan(dir: String, self_path: String, hits: Array) -> void:
	for sub in DirAccess.get_directories_at(dir):
		if not sub in SCAN_SKIP:
			_scan(dir.path_join(sub), self_path, hits)
	for file in DirAccess.get_files_at(dir):
		var path := dir.path_join(file)
		if not file.get_extension() in SCAN_EXT or path == self_path or file in SCAN_SKIP_FILES:
			continue
		_scanned += 1
		var text := FileAccess.get_file_as_string(path)
		for needle in SOLDIER_NEEDLES:
			if text.contains(needle):
				hits.append("%s (%s)" % [path, needle])

# ---- the boarder's body ------------------------------------------------------------------------------------------

## The unit's skinned body (not a role prop: that one has no skin)
func body_of(c: BaseCharacter) -> MeshInstance3D:
	var visual := c.get_node_or_null("CharacterModel") as CharacterVisual
	if visual == null or visual.model == null:
		return null
	for node in visual.model.find_children("*", "MeshInstance3D", true, false):
		if (node as MeshInstance3D).skin != null:
			return node
	return null

## The skinned mesh of a GLB as it was imported (one instance a path, kept out of the tree)
func ref_body(path: String) -> MeshInstance3D:
	if not _refs.has(path):
		_refs[path] = (load(path) as PackedScene).instantiate()
	for node in (_refs[path] as Node).find_children("*", "MeshInstance3D", true, false):
		if (node as MeshInstance3D).skin != null:
			return node
	return null

func verts_of(mi: MeshInstance3D) -> int:
	return mi.mesh.surface_get_array_len(0) if mi and mi.mesh else 0

## The roles a faction's skin must dress in a body of their own -> the path the skin must name ("" = any: the boarder
## of feature install, held by its own fixture); the rest come from the PASS rows of the garment manifest
func own_roles(team: int) -> Dictionary:
	var out := {ROLE: ""}
	var rows: Dictionary = _rows.get(_tag(team), {})
	for role in rows:
		out[StringName(role)] = String(rows[role].glb)
	return out

## The metric name part of the role under check: the faction for the boarder (feature install's names), faction_role else
func _mtag(tag: String) -> String:
	return tag if _role == ROLE else "%s_%s" % [tag, _role]

func _tag(team: int) -> String:
	return (load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin).model_path.get_file().get_basename()

## The mesh RoleLook must put on a unit of `role` in this skin: the role's own body, else the faction body
func _want_mesh(skin: CharacterSkin, role: StringName, shared: MeshInstance3D) -> Mesh:
	var path: String = skin.role_bodies.get(role, "")
	var own := ref_body(path) if path != "" and ResourceLoader.exists(path) else null
	return own.mesh if own else shared.mesh

## The role after `role` in Roles.ORDER: the swap and respawn checks turn the unit into it and back
func _next_role(role: StringName) -> StringName:
	return Roles.ORDER[(Roles.ORDER.find(role) + 1) % Roles.ORDER.size()]

func body_checks(team: int, role: StringName = ROLE, want: String = "") -> void:
	var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
	var tag := skin.model_path.get_file().get_basename()
	var bodies = skin.get("role_bodies")
	var path: String = bodies.get(role, "") if bodies is Dictionary else ""
	if not check("%s: the skin names a %s body (role_bodies: %s%s)" % [tag, role, path, "; the manifest's: " + want if want != "" else ""],
		path != "" and (want == "" or path == want) and ResourceLoader.exists(path), str(bodies)):
		return
	_role = role
	_other = _next_role(role)
	var own := ref_body(path)
	var shared := ref_body(skin.model_path)
	var x := 6.0 * float(team)
	var unit := lone_character(team, Vector3(x, 0.0, 0.0))
	var plain := lone_character(team, Vector3(x + 2.0, 0.0, 0.0)) # no role: the faction body
	Roles.assign(unit, role)
	await frames(2)
	var bm := body_of(unit)
	var om := body_of(plain)
	var wears_own := bm != null and own != null and bm.mesh == own.mesh
	check("%s: the %s spawns with its own body: the mesh of %s (%d vertices; the faction body's %d)" % [tag, role, path.get_file(), verts_of(bm), verts_of(shared)], wears_own)
	check("%s: a unit with no role wears the faction body (%s)" % [tag, skin.model_path.get_file()], om != null and om.mesh == shared.mesh and om.skin == shared.skin)
	var other_mesh := _want_mesh(skin, _other, shared)
	Roles.assign(unit, _other)
	var back := body_of(unit) != null and body_of(unit).mesh == other_mesh
	Roles.assign(unit, role)
	check("%s: a %s that turns %s wears the %s's body (%s), and its own body when it turns %s again" % [tag, role, _other, _other, "the faction's" if other_mesh == shared.mesh else "its own", role],
		back and body_of(unit).mesh == own.mesh)
	if not wears_own:
		unit.free()
		plain.free()
		return
	_height_checks(tag, unit, plain, bm, om)
	_fit_checks(tag, unit, plain, bm, om)
	_clip_checks(tag, unit, plain, bm, om)
	_restyle_check(tag, unit, bm, own, shared)
	await _life_check(tag, unit, own, other_mesh)
	unit.free()
	plain.free()

## Every role with no body of its own wears the faction body, and the skin names no body the manifest did not pass
func faction_body_check(team: int) -> void:
	var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
	var tag := skin.model_path.get_file().get_basename()
	var own := own_roles(team)
	var shared := ref_body(skin.model_path)
	var plain_roles: Array = Roles.ORDER.filter(func(r: StringName) -> bool: return not own.has(r))
	var wrong := []
	for role in plain_roles:
		var unit := lone_character(team, Vector3(6.0 * float(team), 0.0, 8.0))
		Roles.assign(unit, role)
		await frames(1)
		var mi := body_of(unit)
		if mi == null or mi.mesh != shared.mesh or mi.skin != shared.skin:
			wrong.append(role)
		unit.free()
	var extra: Array = skin.role_bodies.keys().filter(func(r) -> bool: return not own.has(StringName(r)))
	check("%s: the roles with no body of their own (%s) wear the faction body (wrong: %s), and the skin names no other body (extra: %s)" % [tag, plain_roles, wrong, extra],
		wrong.is_empty() and extra.is_empty())

func _aabb_height(mi: MeshInstance3D) -> float:
	return (mi.global_transform * mi.get_aabb()).size.y

func _height_checks(tag: String, boarder: BaseCharacter, other: BaseCharacter, bm: MeshInstance3D, om: MeshInstance3D) -> void:
	var hb := _aabb_height(bm)
	var ho := _aabb_height(om)
	metric("install_%s_height_diff_m" % _mtag(tag), absf(hb - ho))
	check("%s: the %s body stands as tall as the faction body (%.3f m against %.3f m, bar %.2f m)" % [tag, _role, hb, ho, HEIGHT_BAR_M], absf(hb - ho) <= HEIGHT_BAR_M)
	var same := boarder.visual.model_height == other.visual.model_height and boarder.head_height == other.head_height and boarder.aim_height == other.aim_height
	for box in ["HeadHitBox", "TorsoHitBox"]:
		var a := boarder.hit_boxes.get_node(box) as Node3D
		var b := other.hit_boxes.get_node(box) as Node3D
		var sa: Shape3D = (a.get_node("CollisionShape3D") as CollisionShape3D).shape
		var sb: Shape3D = (b.get_node("CollisionShape3D") as CollisionShape3D).shape
		same = same and a.position == b.position and (sa.get("radius") == sb.get("radius")) and (sa.get("size") == sb.get("size"))
	check("%s: the %s's model height (%.3f m) and both hit boxes equal those of a unit with no role (the faction body)" % [tag, _role, boarder.visual.model_height], same)

## Trunk p99 and head max distance outside the unit's torso box and head sphere, rest vertices of `mi`, in metres
func _fit(unit: BaseCharacter, mi: MeshInstance3D) -> Vector2:
	var arrays := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var per := bones.size() / verts.size()
	var torso := unit.hit_boxes.get_node("TorsoHitBox") as Node3D
	var half: Vector3 = ((torso.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size * 0.5
	var head := unit.hit_boxes.get_node("HeadHitBox") as Node3D
	var radius: float = ((head.get_node("CollisionShape3D") as CollisionShape3D).shape as SphereShape3D).radius
	var to_torso := torso.global_transform.affine_inverse()
	var trunk := []
	var head_max := 0.0
	for i in verts.size():
		var best := 0
		for k in per:
			if weights[i * per + k] > weights[i * per + best]:
				best = k
		var bone := _short(mi.skin.get_bind_name(bones[i * per + best]))
		var v := mi.global_transform * verts[i]
		if bone in HEAD_BONES:
			head_max = maxf(head_max, v.distance_to(head.global_position) - radius)
		elif bone in TRUNK_BONES:
			var p := to_torso * v
			trunk.append((p.abs() - half).max(Vector3.ZERO).length())
	trunk.sort()
	return Vector2(percentile(trunk, 0.99), head_max)

func _short(bind_name: StringName) -> String:
	var s := String(bind_name)
	return s.substr(s.find("_") + 1) if s.begins_with("mixamorig") else s

func _fit_checks(tag: String, boarder: BaseCharacter, other: BaseCharacter, bm: MeshInstance3D, om: MeshInstance3D) -> void:
	var fb := _fit(boarder, bm)
	var fo := _fit(other, om)
	metric("install_%s_trunk_p99_m" % _mtag(tag), fb.x)
	metric("install_%s_head_max_m" % _mtag(tag), fb.y)
	check("%s: the %s's trunk sticks out of the torso box no more than the faction body's + %.0f cm (p99 %.3f m against %.3f m)" % [tag, _role, FIT_MARGIN_M * 100.0, fb.x, fo.x], fb.x <= fo.x + FIT_MARGIN_M)
	check("%s: the %s's head sticks out of the head sphere no more than the faction body's + %.0f cm (max %.3f m against %.3f m)" % [tag, _role, FIT_MARGIN_M * 100.0, fb.y, fo.y], fb.y <= fo.y + FIT_MARGIN_M)

## The highest point of `mi` skinned on the CPU in the skeleton's current pose, relative to the unit:
## [whole body, head chain, head-chain vertex count]. The head chain is the vertices whose summed HEAD_BONES weight is
## over 0.5 (head accessories count): design note 20:01 2026-11-24, the same rule as the pipeline's clip_top.py. Every
## head-chain vertex is skinned, as clip_top.py does (2026-11-24: with every 2nd vertex a body within about 5 mm of
## the bar could get two verdicts); the rest of the body, data only, is sampled at every 2nd vertex. A plain body's
## deeper torso and bigger arms are the hit-box checks' business, not this one's.
func _skinned_top(unit: BaseCharacter, mi: MeshInstance3D) -> Array:
	var sk := mi.get_node(mi.skeleton) as Skeleton3D
	var mats := []
	var is_head := []
	for k in mi.skin.get_bind_count():
		var bone := sk.find_bone(mi.skin.get_bind_name(k))
		mats.append(sk.global_transform * sk.get_bone_global_pose(bone) * mi.skin.get_bind_pose(k) if bone >= 0 else Transform3D())
		is_head.append(_short(mi.skin.get_bind_name(k)) in HEAD_BONES)
	var arrays := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var per := bones.size() / verts.size()
	var top := -INF
	var head_top := -INF
	var head_n := 0
	for i in verts.size():
		var hw := 0.0
		for k in per:
			if weights[i * per + k] > 0.0 and is_head[bones[i * per + k]]:
				hw += weights[i * per + k]
		if hw <= 0.5 and i % 2 == 1:
			continue
		var p := Vector3.ZERO
		for k in per:
			var w := weights[i * per + k]
			if w > 0.0:
				p += (mats[bones[i * per + k]] as Transform3D) * verts[i] * w
		top = maxf(top, p.y)
		if hw > 0.5:
			head_top = maxf(head_top, p.y)
			head_n += 1
	return [top - unit.global_position.y, head_top - unit.global_position.y, head_n]

func _clip_checks(tag: String, boarder: BaseCharacter, other: BaseCharacter, bm: MeshInstance3D, om: MeshInstance3D) -> void:
	var sk := bm.get_node(bm.skeleton) as Skeleton3D
	var unbound := []
	for k in bm.skin.get_bind_count():
		if sk.find_bone(bm.skin.get_bind_name(k)) < 0:
			unbound.append(bm.skin.get_bind_name(k))
	var ap := boarder.visual.animation_player
	var bad_tracks := []
	for clip in ap.get_animation_list():
		var anim := ap.get_animation(clip)
		for t in anim.get_track_count():
			var bone := String(anim.track_get_path(t).get_concatenated_subnames())
			if bone != "" and sk.find_bone(bone) < 0:
				bad_tracks.append("%s:%s" % [clip, bone])
	check("%s: all %d binds of the %s body resolve on the faction skeleton (%d bones) and every track of its %d clips resolves" % [tag, bm.skin.get_bind_count(), _role, sk.get_bone_count(), ap.get_animation_list().size()],
		unbound.is_empty() and bad_tracks.is_empty() and bm.skin.get_bind_count() == om.skin.get_bind_count(), "unbound %s, tracks %s" % [str(unbound), str(bad_tracks.slice(0, 6))])
	var op := other.visual.animation_player
	boarder.visual.set_process(false)
	other.visual.set_process(false)
	var worst := 0.0
	var worst_clip := ""
	var body_worst := 0.0
	var body_clip := ""
	var drop := 0.0
	var head_n := Vector2i(0, 0)
	for clip in ap.get_animation_list():
		var t := ap.get_animation(clip).length * 0.5
		ap.play(clip, 0.0)
		ap.seek(t, true)
		op.play(clip, 0.0)
		op.seek(t, true)
		var tb: Array = _skinned_top(boarder, bm)
		var to: Array = _skinned_top(other, om)
		head_n = Vector2i(tb[2], to[2])
		if absf(tb[1] - to[1]) > worst:
			worst = absf(tb[1] - to[1])
			worst_clip = "%s (%.2f m against %.2f m)" % [clip, tb[1], to[1]]
		if absf(tb[0] - to[0]) > body_worst:
			body_worst = absf(tb[0] - to[0])
			body_clip = "%s %.2f/%.2f m" % [clip, tb[0], to[0]]
		drop = maxf(drop, boarder.visual.model_height - to[0])
	boarder.visual.set_process(true)
	other.visual.set_process(true)
	metric("install_%s_clip_top_m" % _mtag(tag), body_worst)
	metric("install_%s_head_top_m" % _mtag(tag), worst)
	check("%s: in the middle frame of each of the %d clips the top of the %s's head chain (all %d verts over 0.5 Head + Neck weight; the faction body's %d) stays within %.0f cm of the faction body's (worst %s; whole-body top, data only: worst %s; the clips move the faction top down by up to %.2f m)" % [tag, ap.get_animation_list().size(), _role, head_n.x, head_n.y, CLIP_TOP_M * 100.0, worst_clip, body_clip, drop],
		worst <= CLIP_TOP_M and drop > 0.5 and head_n.x > 0 and head_n.y > 0)

func _restyle_check(tag: String, boarder: BaseCharacter, bm: MeshInstance3D, own: MeshInstance3D, shared: MeshInstance3D) -> void:
	var worn := bm.get_surface_override_material(0) as ShaderMaterial
	var own_tex := (own.mesh.surface_get_material(0) as BaseMaterial3D).albedo_texture
	var shared_tex := (shared.mesh.surface_get_material(0) as BaseMaterial3D).albedo_texture
	var tex = worn.get_shader_parameter("albedo_tex") if worn else null
	var overlay := bm.material_overlay as ShaderMaterial
	check("%s: restyle ran on the %s body: ToonKit's material with the body's own albedo (%s), the team outline over it" % [tag, _role, "own" if tex == own_tex else ("the faction's" if tex == shared_tex else str(tex))],
		worn != null and tex == own_tex and own_tex != shared_tex and overlay != null and overlay.shader == ToonKit.OUTLINE_SHADER)

# ---- online ------------------------------------------------------------------------------------------------------

func client_check() -> void:
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
		for role in own_roles(team):
			var path: String = skin.role_bodies.get(role, "")
			var c := lone_character(team, Vector3(0.0, 0.0, 20.0))
			RoleNet.on_event({0: c}, {"type": RoleNet.EV_ROLE, "unit": 0, "role": Roles.ORDER.find(role)})
			var own := ref_body(path) if path != "" and ResourceLoader.exists(path) else null
			var bm := body_of(c)
			check("online: a %s client that gets the %s's role event draws the %s body (the role event, no new packet)" % [_tag(team), role, path.get_file()],
				own != null and bm != null and bm.mesh == own.mesh and Roles.is_role(c, role))
			c.free()

# ---- one owner: a death and a respawn keep the role's body -------------------------------------------------------

func _respawn(unit: BaseCharacter) -> void:
	unit.health_component.reset()
	unit.reset_for_respawn()
	await frames(1)

func _life_check(tag: String, boarder: BaseCharacter, own: MeshInstance3D, other_mesh: Mesh) -> void:
	var state := boarder.get_node(RoleState.NODE_NAME) as RoleState
	boarder.health_component.take_damage(1.0e6, false)
	await frames(2)
	var died := boarder.health_component.is_dead
	var dead_own := body_of(boarder).mesh == own.mesh
	await _respawn(boarder)
	var back_own := body_of(boarder).mesh == own.mesh
	state.next_role = Roles.def(_other)
	await _respawn(boarder)
	var as_other := body_of(boarder).mesh == other_mesh and Roles.is_role(boarder, _other)
	state.next_role = Roles.def(_role)
	await _respawn(boarder)
	var as_own := body_of(boarder).mesh == own.mesh and Roles.is_role(boarder, _role)
	check("%s: the %s's body survives a death (died: %s, own body on the ground: %s) and a respawn (%s); a respawn as %s wears the %s's body (%s), one as %s its own again (%s)" % [tag, _role, died, dead_own, back_own, _other, _other, as_other, _role, as_own],
		died and dead_own and back_own and as_other and as_own)

# ---- the faction GLBs, read as glTF ------------------------------------------------------------------------------

## [json, bin] of a GLB file ([] when it cannot be read)
func glb_read(path: String) -> Array:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 28 or bytes.decode_u32(0) != 0x46546C67:
		return []
	var n := bytes.decode_u32(12)
	var off := 20 + n
	return [JSON.parse_string(bytes.slice(20, off).get_string_from_utf8()), bytes.slice(off + 8, off + 8 + bytes.decode_u32(off))]

func glb_accessor(g: Array, i: int) -> PackedByteArray:
	var acc: Dictionary = g[0].accessors[i]
	var view: Dictionary = g[0].bufferViews[int(acc.bufferView)]
	var start := int(view.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
	return (g[1] as PackedByteArray).slice(start, start + int(acc.count) * int(COMPONENT_BYTES[int(acc.componentType)]) * int(TYPE_COUNT[acc.type]))

## name -> sha256 of an animation's channels (target node name, path, interpolation, input and output bytes), the sum
## tools/install/splice_glb.py writes into the fixture
func glb_clip_hashes(g: Array) -> Dictionary:
	var out := {}
	for anim in g[0].get("animations", []):
		var h := HashingContext.new()
		h.start(HashingContext.HASH_SHA256)
		for ch in anim.channels:
			var sampler: Dictionary = anim.samplers[int(ch.sampler)]
			h.update(String(g[0].nodes[int(ch.target.node)].name).to_utf8_buffer())
			h.update(String(ch.target.path).to_utf8_buffer())
			h.update(String(sampler.get("interpolation", "LINEAR")).to_utf8_buffer())
			h.update(glb_accessor(g, int(sampler.input)))
			h.update(glb_accessor(g, int(sampler.output)))
		out[anim.name] = h.finish().hex_encode()
	return out

func glb_position_hash(g: Array) -> String:
	for node in g[0].nodes:
		if node.has("mesh") and node.has("skin"):
			var acc := int(g[0].meshes[int(node.mesh)].primitives[0].attributes.POSITION)
			var h := HashingContext.new()
			h.start(HashingContext.HASH_SHA256)
			h.update(glb_accessor(g, acc))
			return h.finish().hex_encode()
	return ""

func glb_checks(team: int, fx) -> void:
	var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
	var tag := skin.model_path.get_file().get_basename()
	var g := glb_read(skin.model_path)
	if not check("%s: the fixture %s and the faction GLB %s read as glTF" % [tag, FIXTURE, skin.model_path], fx is Dictionary and fx.has(tag) and g.size() == 2):
		return
	var want: Dictionary = fx[tag]
	var hashes := glb_clip_hashes(g)
	var same := 0
	for clip in want.clips:
		same += 1 if hashes.get(clip, "") == want.clips[clip] else 0
	check("%s: the %d clips that shipped keep their bytes (%d of them hash to the base build's sampler sums)" % [tag, want.clips.size(), same], same == want.clips.size() and same == 12)
	var got := glb_position_hash(g)
	check("%s: the faction GLB wears the rebaked nc_free body (POSITION sha256 %s, the rigged body's %s)" % [tag, got.left(12), String(want.body_position).left(12)], got == want.body_position)
	var worst := 0.0
	var found := 0
	for node in g[0].nodes:
		if not want.nodes.has(node.name):
			continue
		found += 1
		var rest: Array = want.nodes[node.name]
		var now := [node.get("translation", [0, 0, 0]), node.get("rotation", [0, 0, 0, 1]), node.get("scale", [1, 1, 1])]
		for k in 3:
			for i in (rest[k] as Array).size():
				worst = maxf(worst, absf(float(rest[k][i]) - float(now[k][i])))
	check("%s: all %d nodes (bones, so seats, grips and muzzles) keep the base build's rest (%d found, worst difference %.7f)" % [tag, want.nodes.size(), found, worst],
		found == want.nodes.size() and found == g[0].nodes.size() and worst == 0.0)
	var have := NEW_CLIPS.filter(func(c: String) -> bool: return hashes.has(c))
	check("%s: the %d new clips are in the faction GLB (has %s)" % [tag, NEW_CLIPS.size(), have], have.size() == NEW_CLIPS.size())
	var bodies = skin.get("role_bodies")
	var path: String = bodies.get(ROLE, "") if bodies is Dictionary else ""
	var b := glb_read(path) if path != "" else []
	check("%s: the %s GLB is the showpiece body without clips (%s: POSITION sha256 equals the showpiece's, %d animations)" % [tag, ROLE, path.get_file(), b[0].get("animations", []).size() if b.size() == 2 else -1],
		b.size() == 2 and glb_position_hash(b) == want.boarder_position and not b[0].has("animations"))

## Each PASS row's GLB is its rigged body without clips (feature install2): the faction GLB plays them on the same skeleton
func role_glb_checks(team: int) -> void:
	var tag := _tag(team)
	var rows: Dictionary = _rows.get(tag, {})
	for role in rows:
		var row: Dictionary = rows[role]
		var b := glb_read(row.glb)
		var got := glb_position_hash(b) if b.size() == 2 else "none"
		check("%s: the %s GLB is the manifest's rigged body without clips (%s: POSITION sha256 %s, the row's %s; %d animations)" % [tag, role, String(row.glb).get_file(), got.left(12), String(row.position).left(12), b[0].get("animations", []).size() if b.size() == 2 else -1],
			b.size() == 2 and got == row.position and not b[0].has("animations"))

# ---- the new clips: both skins agree, and the tools play them ---------------------------------------------------

## The turn of each AGREE_BONES bone away from its rest, in the skeleton's space (tests/suites/clips.gd, turns_of)
func turns_of(skin: Array, clip: StringName) -> Array:
	var ap := skin[1] as AnimationPlayer
	var sk := skin[2] as Skeleton3D
	if not ap.has_animation(clip):
		return []
	var out := []
	ap.play(clip, 0.0)
	for phase in AGREE_PHASES:
		ap.seek(ap.get_animation(clip).length * phase / float(AGREE_PHASES), true)
		for bone in AGREE_BONES:
			var i := sk.find_bone(skin[3] + bone)
			out.append(sk.get_bone_global_pose(i).basis.get_rotation_quaternion() * sk.get_bone_global_rest(i).basis.get_rotation_quaternion().inverse())
	ap.stop()
	return out

func disagree(a: Array, b: Array) -> float:
	if a.is_empty() or b.is_empty():
		return INF
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, rad_to_deg((a[i] as Quaternion).angle_to(b[i] as Quaternion)))
	return worst

func agree_checks() -> void:
	var skins := []
	for team in CharacterVisual.TEAM_SKIN_PATHS:
		var skin := load(CharacterVisual.TEAM_SKIN_PATHS[team]) as CharacterSkin
		var model := (load(skin.model_path) as PackedScene).instantiate() as Node3D
		root.add_child(model)
		skins.append([model, model.find_child("AnimationPlayer", true, false), model.find_children("*", "Skeleton3D", true, false)[0], skin.bone_prefix])
	var bar := 0.0
	for clip in AGREE_OLD:
		bar = maxf(bar, disagree(turns_of(skins[0], clip), turns_of(skins[1], clip)))
	metric("install_old_disagree_deg", bar)
	bar += AGREE_MARGIN_DEG
	for clip in NEW_CLIPS:
		var worst := disagree(turns_of(skins[0], StringName(clip)), turns_of(skins[1], StringName(clip)))
		metric("install_%s_disagree_deg" % clip, worst if worst < INF else -1.0)
		check("no twisted hands: on %s both skins turn hands, forearms and head the same way, within %.1f degrees (the old clips' worst + %.0f; worst %.1f)" % [clip, bar, AGREE_MARGIN_DEG, worst], worst <= bar)
	for skin in skins:
		(skin[0] as Node).free()

## A role's tool use plays its clip, offline (RoleState.tool_used) and on a client (the placing event)
func wire_checks() -> void:
	var tool_clips = load("res://scripts/clips/tool_clips.gd") if ResourceLoader.exists("res://scripts/clips/tool_clips.gd") else null
	var x := -20.0
	for role in TOOL_CLIPS:
		var clip: StringName = TOOL_CLIPS[role]
		var c := lone_character(BaseCharacter.Team.BLUE, Vector3(x, 0.0, 30.0))
		x += 3.0
		var state := Roles.assign(c, role)
		await frames(2)
		var ap := c.visual.animation_player
		var before := ap.current_animation
		state.tool_used.emit(role)
		await frames(3)
		var seconds: float = tool_clips.seconds(ap, clip) if tool_clips else INF
		check("a %s's tool use plays %s once (was %s, now %s, for %.2f s; bar %.1f s)" % [role, clip, before, ap.current_animation, seconds, GESTURE_MAX_S],
			before != clip and ap.current_animation == clip and seconds <= GESTURE_MAX_S and ap.get_animation(clip).loop_mode == Animation.LOOP_NONE)
		c.free()
	var sapper := lone_character(BaseCharacter.Team.RED, Vector3(0.0, 0.0, 36.0))
	Roles.assign(sapper, &"sapper")
	await frames(2)
	RoleNet.on_event({0: sapper}, {"type": RoleNet.EV_PLACE, "id": 9_000_001, "kind": RoleNet.KIND_SANDBAGS, "unit": 0, "pos": sapper.global_position + Vector3(0.0, 0.0, -2.0), "yaw": 0.0})
	await frames(3)
	var now := sapper.visual.animation_player.current_animation
	check("online: a client that gets the sandbags' placing event plays sandbag on the sapper (now %s)" % now, now == &"sandbag")
	for node in sapper.get_tree().get_nodes_in_group(Sandbags.GROUP):
		node.free()
	sapper.free()

# ---- the rebaked props (spec 4) ------------------------------------------------------------------------------------

## sha256 of the POSITION bytes of every primitive of the first mesh node (tools/install/props_fixture.py, mesh_hash)
func glb_mesh_hash(g: Array) -> String:
	for node in g[0].nodes:
		if node.has("mesh"):
			var h := HashingContext.new()
			h.start(HashingContext.HASH_SHA256)
			for prim in g[0].meshes[int(node.mesh)].primitives:
				h.update(glb_accessor(g, int(prim.attributes.POSITION)))
			return h.finish().hex_encode()
	return ""

func glb_size(g: Array) -> Vector3:
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for node in g[0].nodes:
		if node.has("mesh"):
			var sc: Array = node.get("scale", [1, 1, 1])
			for prim in g[0].meshes[int(node.mesh)].primitives:
				var acc: Dictionary = g[0].accessors[int(prim.attributes.POSITION)]
				var a := Vector3(acc.min[0] * sc[0], acc.min[1] * sc[1], acc.min[2] * sc[2])
				var b := Vector3(acc.max[0] * sc[0], acc.max[1] * sc[1], acc.max[2] * sc[2])
				lo = lo.min(a)
				hi = hi.max(b)
	return hi - lo

func prop_checks() -> void:
	var fx = JSON.parse_string(FileAccess.get_file_as_string(PROPS))
	if not check("the prop fixture %s reads" % PROPS, fx is Dictionary and fx.has("props") and fx.props.size() >= 30):
		return
	var record := {}
	for line in FileAccess.get_file_as_string(RECORD).split("\n"):
		record[line.get_slice(",", 0)] = line
	var hashed := []
	var wrong_nodes := []
	var no_mesh := []
	var bad_row := []
	var worst := 0.0
	var worst_name := ""
	for name: String in fx.props:
		var row: Dictionary = fx.props[name]
		var path: String = row.path
		var g := glb_read(path)
		if g.size() != 2:
			hashed.append("%s unreadable" % name)
			continue
		if glb_mesh_hash(g) != row.position_sha256:
			hashed.append("%s (%s)" % [name, "still the base mesh" if glb_mesh_hash(g) == row.base_position_sha256 else "another mesh"])
		var nodes := []
		for node in g[0].nodes:
			nodes.append([node.get("name", ""), node.get("translation", [0, 0, 0]), node.get("rotation", [0, 0, 0, 1]), node.get("scale", [1, 1, 1])])
		if JSON.stringify(nodes) != JSON.stringify(row.nodes):
			wrong_nodes.append("%s: %s, base %s" % [name, JSON.stringify(nodes), JSON.stringify(row.nodes)])
		var size := glb_size(g)
		for k in 3:
			var off := absf(size[k] / float(row.size[k]) - 1.0)
			if off > worst:
				worst = off
				worst_name = "%s axis %d: %.3f m vs %.3f m (%s)" % [name, k, size[k], float(row.size[k]), String(row.size_from).get_file()]
		var scene := load(path) as PackedScene
		var inst := scene.instantiate() if scene else null
		if inst == null or inst.find_children("*", "MeshInstance3D", true, false).is_empty():
			no_mesh.append(name)
		if inst:
			inst.free()
		var line: String = record.get(path.trim_prefix("res://"), "")
		var like: Dictionary = row.likeness if row.likeness is Dictionary else {}
		if line.get_slice(",", 1) != "no" or line.get_slice(",", 2) != "trellis2" or not line.contains("iou %s" % like.get("iou", "?")):
			bad_row.append(name)
	metric("install_props", fx.props.size())
	metric("install_props_worst_size_off", worst)
	check("the %d rebaked props ship at the old paths: each mesh's POSITION bytes are the rebake's (wrong: %s)" % [fx.props.size(), hashed.slice(0, 6)], hashed.is_empty())
	check("every rebaked prop keeps the base build's node names and transforms (same names, same scale; %d differ)" % wrong_nodes.size(), wrong_nodes.is_empty(), str(wrong_nodes.slice(0, 3)))
	check("every axis of every rebaked prop is within %d %% of the base's size (worst %.1f %%: %s)" % [roundi(PROP_SIZE_BAR * 100.0), worst * 100.0, worst_name], worst <= PROP_SIZE_BAR and worst_name != "")
	check("every rebaked prop loads with a mesh (none: %s)" % [no_mesh], no_mesh.is_empty())
	check("every rebaked prop's PROVENANCE row says plan B (nvdiffrast no, trellis2) and carries its likeness (wrong: %s)" % [bad_row.slice(0, 8)], bad_row.is_empty())

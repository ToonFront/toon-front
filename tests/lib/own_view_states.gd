extends RefCounted
# Own view (feature ownview): puts the local Player in every state its own view must survive and measures the worst
# frame of each (tests/lib/own_view_probe.gd). Shared by tests/suites/ownview.gd and tools/snapshot_ownview.gd.
#
# A state is driven through the real inputs (Input actions, the role's tool clip, the cart's seat) on a lifted stage
# with open sky; the camera rig answers as in play (ADS blend, the spring arm, the R3 shoulder). Each state is run
# once per camera: the shoulder (R, L) x the pitch (0, up 30, down 30) - the spring arm is real, so a pitch that
# brings the camera to the floor shortens the arm as in play.

const Probe := preload("res://tests/lib/own_view_probe.gd")

const LIFT := Vector3(0.0, 60.0, 400.0) # open sky south of the Cove, out of every bot's way
const STATES: Array[String] = ["stand", "run", "strafe_l", "strafe_r", "crouch", "ads", "fire", "reload", "roll",
	"mantle", "jump", "tool", "gadget", "sidearm", "sidearm_ads", "cart_driver", "cart_left", "cart_right"]
## Roll and mantle may cover the aim (the bars exempt them from the ring)
const MOVES: Array[String] = ["roll", "mantle"]
const CAMS: Array[String] = ["R0", "L0", "Rup", "Rdown", "Lup", "Ldown"]
const PITCH_OF := {"0": 0.0, "up": 30.0, "down": -30.0}
## Sample every n-th physics frame
const EVERY: int = 3

var tc: SceneTree # the test case: frames(n)
var probe := Probe.new()
var stage: Node3D = null
var log_frames: bool = false
## Called on every sample: Callable(state, cam, frame, numbers_by_aspect); the snapshot tool keeps the worst frame
var on_sample: Callable = Callable()

## CameraRig framing vars set at every reset (empty: the shipped framing)
var framing: Dictionary = {}

func _init(test_case: SceneTree) -> void:
	tc = test_case

func frames(n: int) -> void:
	for i in n:
		await tc.physics_frame

## A floor and a 1.1 m ledge box (the mantle), lifted into open sky. Drawn too (kit.PALETTE bone and wood), so a
## windowed shot shows where the unit stands.
func build_stage() -> void:
	stage = Node3D.new()
	stage.name = "OwnViewStage"
	tc.root.add_child(stage)
	_box(LIFT + Vector3(0, -0.5, 0), Vector3(200, 1, 200), Color("e6dcc6"))
	_box(LIFT + Vector3(0, 0.55, -40.0), Vector3(6, 1.1, 2), Color("7a4a2a"))

## The local player of `team`: the match's own (blue), or a fresh Player on red (a client of the red side)
func local_player(gm: GameManager, team: int) -> Player:
	var p: Player = null
	for c in tc.get_nodes_in_group("characters"):
		if c is Player:
			p = c
	if p.team != team:
		var other := gm.player_scene.instantiate() as Player
		other.character_name = "OwnView"
		gm._enter_match(other, team, LIFT + Vector3(0, 0.05, 0))
		gm.player_spawned.emit(other)
		p.queue_free()
		await frames(3)
		p = other
	p.set_physics_process(true)
	p.force_mouse_focus = true
	game_manager = gm
	if gm.arc: # the walk outlasts a match (the 900 s time cap fell in the 4th body): the results screen pauses the tree
		gm.arc.time_cap_seconds = 0.0
	return p

func _box(centre: Vector3, size: Vector3, color: Color) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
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
	stage.add_child(body)
	body.global_position = centre

static func release_all() -> void:
	for a in ["move_forward", "move_backward", "move_left", "move_right", "shoot", "aim", "reload", "jump", "roll", "crouch", "ability_bandage"]:
		if InputMap.has_action(a):
			Input.action_release(a)
	AccessInput.release_all()

## Design note 07:35: before every state the TEST walk (never game code) gives the unit full HP and clears a death. The
## roles' walks add up their damage (reset() healed nothing), and a dead unit ignores crouch and hands the view to the
## killcam. Per body: states begun hurt (not after the gadget state, which halves HP itself), begun dead, lowest HP.
var hurt: int = 0
var revived: int = 0
var hp_low: float = INF
var _last: String = "" # the state run before this reset: the one that did the damage
var game_manager: GameManager = null

func restore_life(p: Player) -> void:
	var hc := p.health_component
	if (hc.is_dead or hc.current_hp < hc.max_hp) and not _last.contains(" gadget "):
		hurt += 1
		hp_low = minf(hp_low, hc.current_hp)
		print("LIFE after %s: hp %.0f/%.0f dead %s" % [_last, hc.current_hp, hc.max_hp, hc.is_dead])
	p.burn_ticks_remaining = 0
	if hc.is_dead:
		revived += 1
		p.set_physics_process(true)
		p.collision_layer = BaseCharacter.TEAM_LAYER[p.team]
		if game_manager:
			game_manager._respawn_at.erase(p)
		for k in p.get_tree().root.find_children("*", "", true, false):
			if k is Killcam:
				(k as Killcam).cancel()
		p.camera.make_current()
	hc.reset()

## Back to a clean stand at the stage's middle, the main weapon drawn, loaded, the camera on `cam`
func reset(p: Player, cam: String, at: Vector3 = LIFT, what: String = "") -> void:
	release_all()
	restore_life(p)
	_last = what if what != "" else "check " + cam
	if p.ride != null and p.ride.has_method("leave"):
		p.ride.leave(p)
	p.velocity = Vector3.ZERO
	p.global_position = at + Vector3(0, 0.05, 0)
	p.rotation = Vector3.ZERO
	var mv := Moves.of(p)
	if mv:
		mv.clear()
	p.switch_weapon(0)
	for w in p.weapons:
		w.reset_state() # full mag, no reload, no fire cooldown (the keg mortar's 1.6 s cooldown spanned two cameras)
	p.bandage_cooldown_timer = 0.0 # each camera's gadget state must start a fresh gadget (a Cook's: a fresh bandage)
	p.bandage_ticks_remaining = 0
	var kit := Roles.state(p)
	if kit:
		kit.gadget_cooldown = 0.0 # feature kits: E is the role's gadget, on its own cooldown
		kit.barge = null
	var rig := p.camera_pivot
	rig.reset()
	for k in framing: # a framing candidate: CameraRig vars, and OwnView vars as "own_<var>" (lean_deg, drop_m, prop_scale)
		if str(k).begins_with("own_"):
			rig.get_node("OwnView").set(str(k).trim_prefix("own_"), framing[k])
		else:
			rig.set(k, framing[k])
	rig.shoulder_side = -1.0 if cam.begins_with("L") else 1.0
	rig.rotation.x = deg_to_rad(PITCH_OF[cam.substr(1)])
	await frames(30) # the shoulder slides over, the clip blends back to idle

## Runs `state` on camera `cam` and returns the worst numbers per aspect: {aspect: {box, ring_pct, screen, ...,
## frame_box, frame_ring}} where box and screen are the maxima and ring_pct the minimum over the sampled frames.
func run_state(p: Player, role: StringName, state: String, cam: String) -> Dictionary:
	var at := LIFT
	if state == "mantle":
		at = LIFT + Vector3(0, 0, -37.6)
	await reset(p, cam, at, "%s %s %s" % [role, state, cam])
	var n := 0
	match state:
		"stand", "gadget":
			if state == "gadget": # feature kits: E, the role's gadget (Cook bandage, Boarder barge, Sapper keg, Lookout bell)
				p.health_component.current_hp = p.health_component.max_hp * 0.5
				Input.action_press("ability_bandage")
			n = 60
		"run":
			Input.action_press("move_forward")
			await frames(20)
			n = 45
		"strafe_l", "strafe_r":
			Input.action_press("move_left" if state == "strafe_l" else "move_right")
			await frames(20)
			n = 45
		"crouch":
			Input.action_press(MoveInput.CROUCH)
			await frames(32) # steady: after the 0.35 s crouch ease (21 frames); the transition is "crouchin"
			n = 45
		"crouchin": # the stand -> crouch transition, sampled from the press (main's strip; not in STATES)
			Input.action_press(MoveInput.CROUCH)
			n = 30
		"ads", "sidearm_ads":
			if state == "sidearm_ads":
				p.switch_weapon(1)
				await frames(30)
			Input.action_press("aim")
			await frames(20)
			n = 45
		"sidearm":
			p.switch_weapon(1)
			await frames(30)
			n = 45
		"fire":
			Input.action_press("shoot")
			n = 60
		"reload":
			p.current_weapon.current_ammo = 0
			Input.action_press("reload")
			n = maxi(30, roundi(p.current_weapon.stats.reload_time * 60.0))
		"roll":
			Input.action_press("move_forward")
			await frames(10)
			Input.action_press(MoveInput.ROLL)
			n = 45
		"mantle":
			Input.action_press("move_forward")
			n = 75
		"jump":
			Input.action_press("jump")
			n = 60
		"tool":
			ToolClips.play_for(p, role)
			var secs := ToolClips.seconds(p.visual.animation_player, Roles.def(role).tool_clip) if Roles.def(role) else INF
			n = clampi(roundi(secs * 60.0), 30, 300) if secs < INF else 60
		"cart_driver", "cart_left", "cart_right":
			var cart := MuleCart.create(p.team, true)
			stage.add_child(cart)
			cart.reset_at(LIFT + Vector3(0, 0.05, 0), 0.0)
			await frames(2)
			cart.board(p, ["cart_driver", "cart_left", "cart_right"].find(state))
			await frames(30)
			n = 45
			var out := await _sample(p, role, state, cam, n)
			release_all()
			if p.ride != null and p.ride.has_method("leave"):
				p.ride.leave(p)
			cart.queue_free()
			await frames(2)
			return out
	var result := await _sample(p, role, state, cam, n)
	release_all()
	return result

## Did the state really happen in this frame? (A PASS counts only when its subject ran.)
static func ran(p: Player, role: StringName, state: String) -> bool:
	var flat := Vector3(p.velocity.x, 0.0, p.velocity.z)
	var mv := Moves.of(p)
	match state:
		"stand": return p.is_on_floor() and flat.length() < 0.3
		"run": return p.is_on_floor() and (-p.global_basis.z).dot(flat) > 3.0
		"strafe_l": return p.is_on_floor() and p.global_basis.x.dot(flat) < -2.0
		"strafe_r": return p.is_on_floor() and p.global_basis.x.dot(flat) > 2.0
		"crouch", "crouchin": return p.crouching
		"ads": return p.camera_pivot.aim_blend > 0.99 and p.current_weapon_index == 0
		"sidearm_ads": return p.camera_pivot.aim_blend > 0.99 and p.current_weapon_index == 1
		"sidearm": return p.current_weapon_index == 1
		"fire": return p.current_weapon.current_ammo < p.current_weapon.stats.magazine_size
		"reload": return p.current_weapon.is_reloading
		"roll": return mv != null and mv.is_rolling()
		"mantle": return mv != null and mv.is_mantling()
		"jump": return not p.is_on_floor() and p.velocity.y > 0.5
		"tool":
			var def := Roles.def(role)
			var ap := p.visual.animation_player if p.visual else null
			return def != null and ap != null and ap.current_animation == def.tool_clip
		"gadget": # it fired (its cooldown is spent only when it did something); a Cook's bandage also runs
			var kit := Roles.state(p)
			return kit != null and kit.role != null and kit.role.gadget != null and kit.gadget_ready_in() > 0.0 \
				and (kit.role.gadget.id != &"field_bandage" or p.bandage_ticks_remaining > 0)
		"cart_driver", "cart_left", "cart_right": return p.ride != null
	return false

func _sample(p: Player, role: StringName, state: String, cam: String, n: int) -> Dictionary:
	var worst := {"ran": 0, "samples": 0, "origin": 0.0, "culled": 0}
	var ov := p.camera_pivot.get_node_or_null("OwnView")
	for a in Probe.ASPECTS:
		worst[a] = {"box": 0.0, "box_body": 0.0, "box_prop": 0.0, "box_gun": 0.0, "ring_pct": 100.0, "ring_all": 100.0, "ring_gun": 100.0, "screen": 0.0, "frame_box": -1, "frame_ring": -1, "clipped": 0,
			"zone": 0.0, "zone_body": 0.0, "zone_prop": 0.0, "zone_gun": 0.0, "zone_other": 0.0, "zone_own": 0.0, "frame_zone": -1, "quad": 0.0, "prop_above": 0,
			"screen_min": 1.0, "body_quad": 0, "body_far": 0, "side": 0.0,
			"body_share": 1.0, "body_rows": 1.0, "parts_off": 0, "body_solid": 1.0}
	var level := state == "stand" and cam.ends_with("0") # the body floor is read standing on the level cameras
	var solid := state.begins_with("crouch") # the crouch lens's body share (Probe.body_solid), crouch states only: a full-screen pass
	var parts := _parts(p) if level else []
	for i in n:
		await frames(1)
		if state == "roll" and i == 1:
			Input.action_release(MoveInput.ROLL)
		if ran(p, role, state):
			worst.ran += 1
		if i % EVERY != 0:
			continue
		worst.samples += 1
		if ov and ov.get("_hidden") == true: # the short-arm cull hid the own unit this sample
			worst.culled += 1
		# R2: how far the crosshair ray starts from the chest (the server clamps it at ShotLine.ORIGIN_RADIUS)
		var chest := p.global_position + Vector3(0.0, p.aim_height, 0.0)
		var ray: Array[Vector3] = p.camera_pivot.aim_ray(chest)
		worst.origin = maxf(worst.origin, ray[0].distance_to(chest))
		var cam_xf := p.camera.get_camera_transform()
		probe.rasterize(probe.world_tris(p), cam_xf, p.camera.fov, p.camera.near)
		var by_aspect := {}
		var side := -signf(p.camera_pivot.shoulder_side) # over the right shoulder the body is framed left of the crosshair
		for a in Probe.ASPECTS:
			var num := probe.numbers(a, side)
			by_aspect[a] = num
			var w: Dictionary = worst[a]
			if num.box > w.box:
				w.box = num.box
				w.box_body = num.box_body
				w.box_prop = num.box_prop
				w.box_gun = num.box_gun
				w.frame_box = i
			w.ring_all = minf(w.ring_all, num.ring_all)
			w.ring_gun = minf(w.ring_gun, num.ring_gun)
			if num.ring_pct < w.ring_pct:
				w.ring_pct = num.ring_pct
				w.frame_ring = i
			w.screen = maxf(w.screen, num.screen)
			w.screen_min = minf(w.screen_min, num.screen)
			w.clipped = maxi(w.clipped, probe.clipped)
			if num.zone > w.zone or w.frame_zone < 0:
				w.zone = num.zone
				w.zone_body = num.zone_body
				w.zone_prop = num.zone_prop
				w.zone_gun = num.zone_gun
				w.zone_other = num.zone_other
				w.frame_zone = i
			w.zone_own = maxf(w.zone_own, num.zone_own) # the zone without the gun, its own worst frame
			w.quad = maxf(w.quad, num.quad)
			w.prop_above = maxi(w.prop_above, num.prop_above)
			w.body_quad += num.body_quad
			w.body_far += num.body_far
			if level:
				var bn := probe.body_numbers(a)
				w.body_share = minf(w.body_share, bn.share)
				w.body_rows = minf(w.body_rows, bn.rows)
				for b: Vector3 in parts:
					w.parts_off += 0 if probe.on_screen(b, a) else 1
			if solid:
				w.body_solid = minf(w.body_solid, probe.body_solid(a))
			w.side = side
		if on_sample.is_valid():
			await on_sample.call(state, cam, i, by_aspect)
	return worst

## The head and both shoulder joints in world space (the body floor: they stay on screen)
func _parts(p: Player) -> Array:
	var visual := p.get_node("CharacterModel") as CharacterVisual
	var sk := visual.find_children("*", "Skeleton3D", true, false)
	if sk.is_empty():
		return []
	var skel := sk[0] as Skeleton3D
	var out: Array = []
	for bone in ["Head", "LeftArm", "RightArm"]:
		var i := skel.find_bone(visual.skin.bone_prefix + bone)
		if i >= 0:
			out.append(skel.global_transform * skel.get_bone_global_pose(i).origin)
	return out

## R2 (design note 21:53 2026-11-24): the farthest an honest crosshair ray starts from the chest, as tests/suites/
## net_unit.gd samples it (every pitch the rig allows, full trauma shaking, 30 frames a pitch) for hip, aimed and
## crouched hip, on both shoulders. Returns {"max": m, "what": state, "by": {state: m}}.
func honest_origin(p: Player) -> Dictionary:
	var rig := p.camera_pivot
	var out := {"max": 0.0, "what": "", "by": {}}
	for side in [1.0, -1.0]:
		for state in ["hip", "aimed", "crouch"]:
			if state == "crouch":
				Input.action_press(MoveInput.CROUCH)
			else:
				Input.action_release(MoveInput.CROUCH)
			rig.is_aiming = state == "aimed"
			rig.shoulder_side = side
			await frames(40)
			var pitch := CameraRig.PITCH_MIN
			while pitch <= CameraRig.PITCH_MAX + 0.001:
				rig.rotation.x = minf(pitch, CameraRig.PITCH_MAX)
				for i in 30:
					rig.trauma = 1.0
					await frames(1)
					var chest := p.global_position + Vector3(0.0, p.aim_height, 0.0)
					var d := (rig.aim_ray(chest)[0] as Vector3).distance_to(chest)
					var what := "%s %s%s" % [state, "R" if side > 0.0 else "L", "" if state != "crouch" or p.crouching else " (not crouched)"]
					out.by[what] = maxf(out.by.get(what, 0.0), d)
					if d > out.max:
						out.max = d
						out.what = "%s pitch %.0f" % [what, rad_to_deg(rig.rotation.x)]
				pitch += deg_to_rad(10.0)
	Input.action_release(MoveInput.CROUCH)
	rig.is_aiming = false
	rig.trauma = 0.0
	rig.rotation.x = 0.0
	rig.shoulder_side = 1.0
	await frames(30)
	return out

class_name CharacterVisual
extends Node3D
# What a Trooper looks and sounds like: the model (whichever skin is installed), its team colours, its
# animation clips, the death topple, the status effects and the unit's voice. It reads the unit's state and
# listens to its signals; the rules in BaseCharacter never ask this node for anything but its measurements.

## A sound was played on this unit's voice
signal voiced(stream: AudioStream)

## Each team's own skin. A team whose model is not installed wears the other team's (never humans against robots).
const TEAM_SKIN_PATHS := {BaseCharacter.Team.BLUE: "res://data/skins/blue.tres", BaseCharacter.Team.RED: "res://data/skins/red.tres"}
## Every skin, in order of preference: the first whose model file exists is worn when the team's own is missing
const SKIN_PATHS: Array[String] = ["res://data/skins/blue.tres", "res://data/skins/red.tres", "res://data/skins/robot.tres"]

const TEAM_COLORS := {BaseCharacter.Team.BLUE: Color(0.16, 0.42, 0.95), BaseCharacter.Team.RED: Color(0.92, 0.2, 0.16)}
const TROUSER_COLOR := Color(0.2, 0.22, 0.3)
const ANTENNA_COLOR := Color(1.0, 0.85, 0.2)
const BURN_COLOR := Color(1.0, 0.55, 0.1)
const HEAL_COLOR := Color(0.35, 1.0, 0.45)
const TOPPLE_TIME: float = 0.35
const WALK_SPEED_THRESHOLD: float = 0.5
## The clip names a character model may carry. idle, walk and jump are required; a model without back or a
## strafe plays walk there, and one without death topples over instead.
const CLIPS: Array[StringName] = [&"idle", &"walk", &"back", &"strafe_l", &"strafe_r", &"jump", &"death"]
const FORWARD_SECTOR_DEG: float = 50.0 # moving within this angle of straight ahead is "walk"
const BACK_SECTOR_DEG: float = 130.0 # moving beyond this angle from straight ahead is "back"
const SECTOR_HYSTERESIS_DEG: float = 10.0 # width of the band around a sector edge in which the clip does not change
## A model holds its guns with both hands when, standing in its hold stance, each palm gets to its grip on every
## weapon with the arm no straighter than this share of its length
const TWO_HAND_REACH: float = 0.97
const HURT_SFX_GAP_S: float = 0.12 # in game ticks, never the wall clock (feature unstick: a sim must not follow the wall speed)
## A gesture clip (a shout's cheer, a role's tool clip) holds the walking clips off for this many seconds, set on the
## unit by Shouts and ToolClips and counted down here in process delta, the clock the clip itself plays on (lane
## unstick 2026-11-24: a Time.get_ticks_msec deadline made a fast sim hold the pose, and the keg's muzzle with the
## chest, longer than a slow one)
const GESTURE_META := &"gesture_left_s"
const VOICE_MAX_DISTANCE: float = 45.0

const SFX_JUMP: AudioStream = preload("res://assets/audio/jump.ogg")
const SFX_HURT: AudioStream = preload("res://assets/audio/enemy_hurt.ogg")
const SFX_POP: AudioStream = preload("res://assets/audio/pop.wav")
const SFX_LAND: AudioStream = preload("res://assets/audio/land.wav")

var skin: CharacterSkin = null
var model: Node3D = null
var animation_player: AnimationPlayer = null
## The model's standing orientation and scale; the death topple rotates away from it and a respawn returns to it
var rest_basis: Basis = Basis.IDENTITY
## Height of the model as worn, in metres (measured from its meshes in the rest pose)
var model_height: float = 1.8

var _unit: BaseCharacter = null
var _death_tween: Tween = null
var _outline: ShaderMaterial = null
var _team_color: Color = Color.WHITE
var _marker: MeshInstance3D = null
var _flames: GPUParticles3D = null
var _heal: GPUParticles3D = null
var _voice := AudioStreamPlayer3D.new()
## No sound on this unit's voice (set by a match server, see NetServer._lean)
var silent: bool = false
var _last_hurt_tick: int = -1000000 # long before the first hurt
var _hold: WeaponHold = null
## Lane kitfeel: seconds left after a shot in which no tool gesture starts; the clip a tool's gesture plays (&"": none).
## ToolClips is not named here: it closes a load cycle (bot.tscn)
const GUN_WINS_S: float = 0.2
var shot_left: float = 0.0
var tool_clip: StringName = &""
var aim: AimPitch = null # feature aimpitch: the chest and the gun tilt with the aim (scripts/arms/aim_pitch.gd)
var _contact: MeshInstance3D = null # the soft dark blob under the feet
var _skeleton: Skeleton3D = null
var _state: StringName = &"idle"
var _rng := RandomNumberGenerator.new() # never the global generator: a seeded match must not shift

## Set to a skin file to make the next units wear it whatever is installed ("" = the first installed one)
static var forced_skin_path: String = ""

## The skin a new unit wears: the forced one, else its team's, else the first whose model is installed
static func pick_skin(team: int = -1) -> CharacterSkin:
	PrivateAssets.tell_once()
	var order: Array[String] = []
	if forced_skin_path != "":
		order.append(forced_skin_path)
	if TEAM_SKIN_PATHS.has(team):
		order.append(TEAM_SKIN_PATHS[team])
	order.append_array(SKIN_PATHS)
	for path in order:
		var candidate := load(path) as CharacterSkin
		if candidate and candidate.exists():
			return candidate
	return null

func _ready() -> void:
	var wearer := get_parent() as BaseCharacter # its team is set before it enters the tree
	skin = pick_skin(wearer.team if wearer else -1)
	model = (load(skin.model_path) as PackedScene).instantiate() as Node3D
	add_child(model)
	_scale_model(skin.model_scale)
	if skin.fit_height_m > 0.0:
		# every skin of a team game stands equally tall, whatever size its model was made at
		_scale_model(skin.model_scale * skin.fit_height_m / model_height)
	var skeletons := model.find_children("*", "Skeleton3D", true, false)
	_skeleton = skeletons[0] as Skeleton3D if not skeletons.is_empty() else null
	animation_player = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if animation_player:
		# glTF clips import as one-shots: every clip loops but the death, which ends lying down
		for clip in CLIPS:
			if animation_player.has_animation(clip):
				animation_player.get_animation(clip).loop_mode = Animation.LOOP_NONE if clip == &"death" else Animation.LOOP_LINEAR
	# a soft dark blob under the feet (the world kit's pieces have one too): the unit stands on the ground
	_contact = MeshInstance3D.new()
	var blob := PlaneMesh.new()
	blob.size = Vector2(1.5, 1.5) / rest_basis.get_scale().x
	blob.material = ContactBlobs.material()
	_contact.mesh = blob
	_contact.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_contact.position = Vector3(0.0, ContactBlobs.LIFT / rest_basis.get_scale().x, 0.0)
	add_child(_contact)
	_voice.stream = AudioStreamPolyphonic.new()
	_voice.bus = &"World"
	_voice.max_distance = VOICE_MAX_DISTANCE
	_voice.unit_size = 6.0
	_voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	add_child(_voice)
	_voice.play()

## Called by the unit once its own nodes are ready: dress it in its team's colours and wire the feedback
func attach(unit: BaseCharacter) -> void:
	_unit = unit
	_rng.seed = hash(unit.character_name) + int(unit.team)
	_team_color = TeamPalette.color(unit.team) # the player's colour preset (TEAM_COLORS by default)
	unit.fit_body(skin, model_height)
	_dress()
	_build_weapon_hand()
	_build_marker()
	_build_status_effects()
	unit.jumped.connect(play_sfx.bind(SFX_JUMP, -6.0))
	unit.landed.connect(func(_speed: float) -> void: play_sfx(SFX_LAND, -4.0))
	unit.ability_bandage_used.connect(play_sfx.bind(SFX_POP, -3.0))
	unit.respawned.connect(_on_respawned)
	unit.health_component.damage_taken.connect(_on_damage_taken)
	unit.health_component.died.connect(_on_died)
	HitFlinch.attach(self, unit)
	Footsteps.attach(self, unit) # the footfalls: when, on what, how they sound

func team_color() -> Color:
	return _team_color

## Draws the unit in its team's colour on this screen again (the player changed the colour preset)
func repaint() -> void:
	_team_color = TeamPalette.color(_unit.team)
	_outline.set_shader_parameter("outline_color", BURN_COLOR if _flames.emitting else _team_color)

# glTF models face +Z, the game's forward is -Z: turn the model round, scale it, and measure what stands there
func _scale_model(model_scale: float) -> void:
	rest_basis = Basis(Vector3.UP, PI).scaled(Vector3.ONE * model_scale)
	transform.basis = rest_basis
	model_height = _measure_height()

func _measure_height() -> float:
	var box := AABB()
	var first := true
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		var part: AABB = mesh_instance.global_transform * mesh_instance.get_aabb()
		box = part if first else box.merge(part)
		first = false
	return box.size.y if not first and box.size.y > 0.1 else 1.8

func _dress() -> void:
	if skin.repaint_in_team_colours:
		for node in model.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := node as MeshInstance3D
			var colour := _team_color
			if mesh_instance.name.begins_with("leg"):
				colour = TROUSER_COLOR
			elif mesh_instance.name.begins_with("arm"):
				colour = colour.lightened(0.25)
			elif mesh_instance.name == "antenna":
				colour = ANTENNA_COLOR
			mesh_instance.material_override = ToonKit.flat(colour, 0.35)
	else:
		# The model keeps its own textures; only the lighting model changes
		ToonKit.restyle(model, skin.unit_look())
	# Either way the team reads from the outline, at any distance and under any texture
	_outline = ToonKit.outline(_team_color, skin.outline_width_px)
	for node in model.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).material_overlay = _outline

# A skinned model holds the gun with both hands: after the clip has posed the body, WeaponHold puts each palm on the
# drawn weapon's grip, so no walk cycle swings an arm away from the gun. A skin may also bring its own guns.
func _build_weapon_hand() -> void:
	if _unit.weapon_holder == null:
		return
	for weapon in _unit.weapons:
		HeroArms.dress(weapon, &"", skin) # the skin's own model of the weapon it holds (scripts/arms/hero_arms.gd)
		if weapon is PugPistol:
			weapon.position = skin.pistol_offset
		weapon.shot_fired.connect(_on_shot) # lane kitfeel: the gun wins over a tool's gesture
	if skin.bone_prefix == "" or _skeleton == null:
		return
	if animation_player and animation_player.has_animation(&"idle"):
		# the hold stance: WeaponHold measures from it whether the arms can reach the grips at all
		animation_player.play(&"idle")
		animation_player.seek(0.0, true)
	_hold = WeaponHold.new()
	_hold.name = "WeaponHold"
	_skeleton.add_child(_hold)
	if not _hold.setup(_unit, skin):
		_hold.queue_free()
		_hold = null
		return
	aim = AimPitch.new()
	aim.name = AimPitch.NODE_NAME
	_skeleton.add_child(aim)
	_skeleton.move_child(aim, _hold.get_index()) # after the clip and CrouchPose, before the hands are solved
	if not aim.setup(_unit, skin.bone_prefix, _hold):
		aim.queue_free()
		aim = null

## True while the model's hands are held on the weapon
func holds_weapon() -> bool:
	return _hold != null and _hold.active

## How far each palm is from its grip, in metres (x right hand, y left hand; INF when that hand holds nothing)
func hold_gap() -> Vector2:
	return _hold.hand_gap() if _hold else Vector2(INF, INF)

## How far each hand reaches, as a share of its straight arm (x right, y left)
func hold_reach() -> Vector2:
	return _hold.reach() if _hold else Vector2.ZERO

## True when this model, standing in its hold stance, gets each palm to its grip on every weapon it carries
## (reach <= TWO_HAND_REACH of the straight arm), and at least one of them is held with both hands
func fit_for_two_hands() -> bool:
	if _hold == null:
		return false
	var two_handed := false
	for weapon in _unit.weapons:
		var reach := _hold.stance_reach(weapon)
		if maxf(reach.x, reach.y) > TWO_HAND_REACH:
			return false
		two_handed = two_handed or reach.y > 0.0
	return two_handed

## The numbers behind fit_for_two_hands, for a report: the reach each grip asks of each arm
func arm_fit_report() -> String:
	if _hold == null:
		return "no skeleton hold on this skin"
	var parts: PackedStringArray = []
	for weapon in _unit.weapons:
		var stance := _hold.stance_reach(weapon)
		var rest := _hold.stance_reach(weapon, &"rest")
		parts.append("%s right %.3f left %.3f (from the rest pose %.3f / %.3f)" % [weapon.weapon_name, stance.x, stance.y, rest.x, rest.y])
	return "reach in the hold stance, limit %.2f of a %.3f m arm: %s" % [TWO_HAND_REACH, _hold.arm_length_m, "; ".join(parts)]

## What the body is doing, as one of CLIPS (the clip that plays may be a stand-in: see clip_for)
func locomotion_state() -> StringName:
	return _state

## Which way the body's spine points: hips to head on a skinned model (a death clip lays it down without
## turning this node), else this node's own up axis (the topple)
func body_up() -> Vector3:
	if _skeleton and skin.bone_prefix != "":
		var hips := _skeleton.find_bone(skin.bone_prefix + "Hips")
		var head := _skeleton.find_bone(skin.bone_prefix + "Head")
		if hips >= 0 and head >= 0:
			return (_skeleton.global_transform.basis * (_skeleton.get_bone_global_pose(head).origin - _skeleton.get_bone_global_pose(hips).origin)).normalized()
	return global_transform.basis.y.normalized()

## What a body moving at `local_velocity` (its own space: -Z ahead, +X right) is doing, as one of CLIPS.
## `current` is the last answer: within SECTOR_HYSTERESIS_DEG of a sector edge the answer does not change, so a
## unit moving along an edge does not flicker between two clips.
static func pick_state(local_velocity: Vector3, on_floor: bool, dead: bool, current: StringName = &"") -> StringName:
	if dead:
		return &"death"
	if not on_floor:
		return &"jump"
	var flat := Vector2(local_velocity.x, local_velocity.z)
	if flat.length() <= WALK_SPEED_THRESHOLD:
		return &"idle"
	var off_ahead := absf(rad_to_deg(atan2(flat.x, -flat.y))) # 0 = straight ahead, 180 = straight back
	var strafe: StringName = &"strafe_r" if flat.x > 0.0 else &"strafe_l"
	var slack := SECTOR_HYSTERESIS_DEG * 0.5
	if off_ahead <= FORWARD_SECTOR_DEG + (slack if current == &"walk" else -slack if current == strafe else 0.0):
		return &"walk"
	if off_ahead >= BACK_SECTOR_DEG + (-slack if current == &"back" else slack if current == strafe else 0.0):
		return &"back"
	return strafe

## The clip that shows a state on a model: `has` answers whether the model carries a clip. A model without
## back or a strafe walks there, one without jump idles in the air, and "" means no clip (death: topple instead).
static func clip_for(state: StringName, has: Callable) -> StringName:
	if has.call(state):
		return state
	if state in [&"back", &"strafe_l", &"strafe_r"] and has.call(&"walk"):
		return &"walk"
	return &"idle" if state != &"death" and has.call(&"idle") else &""

## The clip a body should play: pick_state, then clip_for
static func pick_clip(local_velocity: Vector3, on_floor: bool, dead: bool, has: Callable, current: StringName = &"") -> StringName:
	return clip_for(pick_state(local_velocity, on_floor, dead, current), has)

# A small chevron over the head. Mates show through walls (you always know where your squad is);
# enemies are hidden by cover like the rest of them. The player's own unit has none.
func _build_marker() -> void:
	if _unit.is_player_controlled():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for corner: Vector3 in [Vector3(-0.5, 0.5, 0), Vector3(0.5, 0.5, 0), Vector3(0, -0.5, 0)]:
		st.add_vertex(corner)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = _team_color.lightened(0.15)
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.billboard_keep_scale = true
	material.fixed_size = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.no_depth_test = _unit.team == BaseCharacter.Team.BLUE
	material.render_priority = 5
	_marker = MeshInstance3D.new()
	_marker.mesh = st.commit()
	_marker.material_override = material
	_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.scale = Vector3.ONE * 0.022
	_marker.top_level = true
	add_child(_marker)
	EnemyCue.attach(self, _unit, _marker) # who is a mate and who an enemy is this screen's to say (scripts/access/)

func _build_status_effects() -> void:
	_flames = FxKit.emitter({"amount": 14, "lifetime": 0.5, "one_shot": false, "color": BURN_COLOR, "direction": Vector3.UP, "spread": 20.0,
		"speed": Vector2(0.8, 1.8), "gravity": Vector3(0, 2.5, 0), "size": Vector2(0.18, 0.4), "box": Vector3(0.3, 0.5, 0.25)})
	_heal = FxKit.emitter({"amount": 8, "lifetime": 0.9, "one_shot": false, "color": HEAL_COLOR, "direction": Vector3.UP, "spread": 8.0,
		"speed": Vector2(0.9, 1.4), "gravity": Vector3.ZERO, "size": Vector2(0.12, 0.2), "box": Vector3(0.35, 0.4, 0.35)})
	for particles: GPUParticles3D in [_flames, _heal]:
		particles.top_level = true
		add_child(particles)

## Plays a one-shot on the unit's own voice. No node is created: the voice is one polyphonic player.
## Silent (a match server: nobody listens) plays nothing; the signal still goes out.
func play_sfx(stream: AudioStream, volume_db: float = 0.0, pitch: float = 1.0) -> void:
	var playback := FxKit.voice(_voice)
	if playback and not silent:
		playback.play_stream(stream, 0.0, volume_db, pitch)
	voiced.emit(stream)

func _process(delta: float) -> void:
	if _unit == null:
		return
	shot_left = maxf(0.0, shot_left - delta)
	if _unit.has_meta(GESTURE_META):
		var left := float(_unit.get_meta(GESTURE_META)) - delta
		if left > 0.0: _unit.set_meta(GESTURE_META, left)
		else: _unit.remove_meta(GESTURE_META)
	var alive := not _unit.health_component.is_dead
	_contact.visible = alive and _unit.is_on_floor()
	var centre := _unit.global_position + Vector3(0.0, model_height * 0.5, 0.0)
	if _marker:
		_marker.visible = alive
		_marker.global_position = _unit.global_position + Vector3(0.0, model_height * skin.marker_height, 0.0)
	var burning := alive and _unit.is_burning()
	if _flames.emitting != burning:
		_flames.emitting = burning
		_outline.set_shader_parameter("outline_color", BURN_COLOR if burning else _team_color)
	_flames.global_position = centre
	var healing := alive and _unit.is_bandaging()
	if _heal.emitting != healing:
		_heal.emitting = healing
	_heal.global_position = centre
	_state = pick_state(_unit.global_transform.basis.inverse() * _unit.velocity, _unit.is_on_floor(), not alive, _state)
	if aim: aim.on = false # feature aimpitch: eased off while another clip below draws the body
	if not alive or not animation_player:
		return # a dead body's clip (or topple) was started by _on_died
	if RollClips.takes_over(self, _unit): return # feature clips2: the dodge roll draws a roll (scripts/clips/roll_clips.gd)
	if MantleClips.takes_over(self, _unit): return # feature clips2: the mantle draws a climb (scripts/clips/mantle_clips.gd)
	if BodyClips.takes_over(self, _unit): # a cart seat plays drive, a winner victory (scripts/clips/body_clips.gd)
		return
	if _unit.has_meta(GESTURE_META): return # feature charm: a shout's cheer clip (or a tool clip) plays out
	if aim: aim.on = true # feature aimpitch: the standing and moving clips take the aim pitch
	if TurnSteps.takes_over(self, _unit, _state): return # feature clips2: a standing turn steps round (scripts/clips/turn_steps.gd)
	var speed_scale := 1.0
	if _state in [&"walk", &"back", &"strafe_l", &"strafe_r"]:
		var ground_speed := Vector2(_unit.velocity.x, _unit.velocity.z).length()
		speed_scale = clampf(ground_speed / (BaseCharacter.BACKWARD_SPEED if _state == &"back" else BaseCharacter.RUN_SPEED), 0.5, 1.3)
	var clip := EightWay.clip_for(_state, _unit.global_transform.basis.inverse() * _unit.velocity, animation_player.current_animation, clip_for(_state, animation_player.has_animation), animation_player) # feature clips2: the diagonals
	if clip != &"" and animation_player.current_animation != clip:
		animation_player.play(clip, 0.12)
	animation_player.speed_scale = speed_scale

# Lane kitfeel: the round leaves the gun as the gun's hold draws it. Runs before shot_resolved (WeaponBase.fire,
# NetClient._draw_shot), so the tracer starts at the muzzle this frame shows.
func _on_shot(_is_blazing: bool) -> void:
	if silent:
		return
	shot_left = GUN_WINS_S
	end_gesture()

## Lane kitfeel: the left hand's key pose (ToolClips). False: this model has no hold
func reach_for(goal: Vector3, seconds: float) -> bool:
	if _hold == null or not _hold.active:
		return false
	_hold.reach_for(goal, seconds)
	return true

## Lane kitfeel: ends a tool's gesture now: the clip, the hand and the gun in one frame. A shout's cheer plays on.
func end_gesture() -> bool:
	var hand := _hold != null and (_hold.reach_left() > 0.0 or _hold.freed > 0.0)
	var body: bool = animation_player != null and _unit != null and _unit.has_meta(GESTURE_META) and tool_clip != &"" and animation_player.current_animation == tool_clip
	if body:
		_unit.remove_meta(GESTURE_META)
		var clip := clip_for(_state, animation_player.has_animation)
		if clip != &"":
			animation_player.play(clip, 0.0)
			animation_player.advance(0.0)
		if aim:
			aim.on = true
			aim.drawn = aim.target()
	if _hold and (body or hand):
		_hold.pitch = aim.drawn if aim else 0.0
		_hold.snap_back()
	return body or hand

func _on_damage_taken(_amount: float, _is_headshot: bool, _attacker: Node) -> void:
	var now := Engine.get_physics_frames() # the game's ticks: a disabled visual (a match server's) still counts them
	if now - _last_hurt_tick >= roundi(HURT_SFX_GAP_S * Engine.physics_ticks_per_second):
		_last_hurt_tick = now
		play_sfx(SFX_HURT, -5.0, _rng.randf_range(0.92, 1.08))

# The body goes down instead of standing there until it respawns: its death clip plays and holds its last frame,
# or (a model without one) it falls over backwards. The hands let go of the gun, and the gun goes.
# A unit killed in the air is lowered to the ground while it falls.
func _on_died(_killer: Node) -> void:
	_state = &"death"
	if _unit.has_meta(GESTURE_META): _unit.remove_meta(GESTURE_META) # lane kitfeel (K6): the gesture ends with the death
	if _hold:
		_hold.release()
	if silent: # a lean server's visual (net_server._lean): Godot 4.3 never steps nor drops a tween bound to a disabled node (feature leaks)
		return
	if _death_tween:
		_death_tween.kill()
	_death_tween = create_tween().set_parallel(true)
	var has_death_clip := animation_player != null and animation_player.has_animation(&"death")
	if has_death_clip:
		animation_player.speed_scale = 1.0
		DeathClips.begin(self, _unit, _killer, _death_tween) # feature deaths: the pose holds, then a fall away from the shot (scripts/clips/death_clips.gd)
		_death_tween.tween_interval(TOPPLE_TIME)
	else:
		_death_tween.tween_method(func(angle: float) -> void: transform.basis = Basis(Vector3.RIGHT, angle) * rest_basis, 0.0, PI / 2.0, TOPPLE_TIME)\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	var from := _unit.global_position + Vector3(0.0, 0.3, 0.0)
	var ground := _unit.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 30.0, 1))
	if not ground.is_empty() and from.y - 0.3 - ground.position.y > 0.05:
		_death_tween.tween_property(self, "position:y", ground.position.y - _unit.global_position.y, TOPPLE_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	if _unit.weapon_holder:
		_unit.weapon_holder.visible = false
	if animation_player and not has_death_clip:
		animation_player.pause()

func _on_respawned() -> void:
	_state = &"idle"
	if animation_player:
		animation_player.play(&"idle")
	if _death_tween:
		_death_tween.kill()
		_death_tween = null
	transform = Transform3D(rest_basis, Vector3.ZERO)
	if _unit.weapon_holder:
		_unit.weapon_holder.visible = true
	if _hold:
		_hold.take_hold()
	_outline.set_shader_parameter("outline_color", _team_color)

# A node made in a member's initializer joins the tree in _ready; when this node is freed without ever entering the tree
# (a Main the web build's guard drops, scripts/front/match_loader.gd), it goes with this one instead of leaking
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for held: Variant in [_voice]:
			if is_instance_valid(held) and (held as Node).get_parent() == null:
				(held as Node).free()

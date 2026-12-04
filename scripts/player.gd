class_name Player
extends BaseCharacter
# The human player's Trooper: turns keyboard and mouse into the same verbs the bots use
# (step_movement, fire_weapon, the abilities). The view belongs to CameraRig.
# This is the one place the player's input is read. A touch screen comes in through `touch` (a TouchIntent the
# touch layer fills); with no touch in use it stays inactive and every line below runs on keyboard and mouse.

@export var mouse_sensitivity: float = 0.0022

var is_aiming: bool = false
var is_shooting: bool = false

# A headless engine cannot capture the cursor; tests set this to drive the "cursor captured" paths
var force_mouse_focus: bool = false
## What the thumbs ask for (scripts/touch_controls.gd writes it). Inactive unless a touch screen is in use.
var touch := TouchIntent.new()
## Aim assist: on only while touch is in use (never for the mouse)
var aim_assist := AimAssist.new()
var _touch_aim_was: bool = false
## Online (scripts/net/net_client.gd): the client reads the input, predicts this unit and sends the commands
var net_driver: Callable = Callable()

@onready var camera_pivot: CameraRig = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D

func _ready() -> void:
	super._ready()
	MoveInput.ensure_actions() # the roll and shoulder-swap keys (scripts/moves)
	# (a web page on a touch screen has no pointer to lock: asking for it only logs an error there)
	if not (OS.has_feature("web") and DisplayServer.is_touchscreen_available()):
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	health_component.damage_taken.connect(func(amount: float, _is_headshot: bool, _attacker: Node) -> void: camera_pivot.on_damage(amount))
	landed.connect(func(_fall_speed: float) -> void: camera_pivot.on_landed())
	respawned.connect(camera_pivot.reset)
	for weapon in weapons:
		weapon.shot_fired.connect(func(_is_blazing: bool) -> void: camera_pivot.on_shot(weapon.stats))

func is_player_controlled() -> bool:
	return true

func has_mouse_focus() -> bool:
	return force_mouse_focus or touch.active or Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED

## Turns the view: yaw to the left and pitch up, in radians. The mouse, the touch layer and the aim assist all
## turn it through here.
func look(yaw: float, pitch: float) -> void:
	rotate_y(yaw)
	camera_pivot.add_pitch(pitch)

## A look drag from the touch layer, in radians. The aim assist's friction slows it on a target.
func look_from_touch(yaw: float, pitch: float) -> void:
	if health_component.is_dead:
		return
	var turn := aim_assist.slow(self, Vector2(yaw, pitch) * camera_pivot.look_scale())
	aim_assist.note_input()
	look(turn.x, turn.y)

func _unhandled_input(event: InputEvent) -> void:
	if touch.active and event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return # the engine's mouse copy of a finger: the touch layer has the finger already
	# A click captures the cursor again after something released it
	if event is InputEventMouseButton and event.pressed and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

	if event is InputEventMouseMotion and has_mouse_focus() and not health_component.is_dead:
		var turn: float = mouse_sensitivity * GameSettings.sensitivity_scale * camera_pivot.look_scale()
		look(-event.relative.x * turn, -event.relative.y * turn)

func _physics_process(delta: float) -> void:
	if net_driver.is_valid():
		net_driver.call(delta)
		return
	process_abilities_and_buffs(delta)
	if health_component.is_dead:
		return
	if Input.is_action_just_pressed("use") and not SiegeHooks.reviving(self): # a downed mate in reach takes the press first (scripts/siege/siege_crew.gd)
		if RideHooks.use.is_valid(): RideHooks.use.call(self) # the mule cart, a keg (scripts/vehicles/cart_depot.gd)
	var has_focus := has_mouse_focus()

	# On a touch screen the thumbs' intents stand in for the keys and buttons (the engine's mouse copy of a finger
	# would otherwise press "shoot" wherever the screen is touched)
	var by_touch := touch.active
	aim_assist.enabled = by_touch and aim_assist.config.for_touch
	if Input.is_action_just_pressed("jump") or (by_touch and touch.take(&"jump")):
		request_jump()
	if Input.is_action_just_pressed("weapon_1"):
		switch_weapon(0)
	elif Input.is_action_just_pressed("weapon_2"):
		switch_weapon(1)
	elif by_touch and touch.take(&"swap_weapon") and weapons.size() > 1:
		switch_weapon((current_weapon_index + 1) % weapons.size())
	if (Input.is_action_just_pressed("reload") or (by_touch and touch.take(&"reload"))) and current_weapon:
		current_weapon.start_reload()
	if has_kit():
		pass # feature kits: buttons 2 and 3 (E, Q) are the role's gadget and big moment: RoleLayer reads them
	elif Input.is_action_just_pressed("ability_bandage") or (by_touch and touch.take(&"bandage")):
		use_bandage()
	elif Input.is_action_just_pressed("ability_blazing") or (by_touch and touch.take(&"blazing")):
		use_blazing_barrel()

	is_aiming = has_focus and (touch.aim_held if by_touch else AccessInput.held(&"aim"))
	camera_pivot.is_aiming = is_aiming
	RifleCharge.step(self, is_aiming, delta) # lane deadeye: the Long Rifle charges while the sight is up (NetSim.step online)
	if by_touch and is_aiming and not _touch_aim_was:
		aim_assist.on_aim_pressed(self)
	_touch_aim_was = by_touch and is_aiming

	is_shooting = has_focus and (touch.fire_held if by_touch else Input.is_action_pressed("shoot"))
	var shoot_pressed := touch.take(&"fire_pressed") if by_touch else Input.is_action_just_pressed("shoot")
	if by_touch and TouchAutoFire.held(self): # GAME_DESIGN 7.5: auto-fire on touch (scripts/touch_auto_fire.gd)
		is_shooting = true
		shoot_pressed = true
	if current_weapon:
		current_weapon.process_weapon(delta, is_shooting)
		if is_shooting and (current_weapon.stats.is_automatic or shoot_pressed):
			attempt_shoot()

	# Locomotion (WASD or the move stick), relative to where the body faces
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_backward")
	if by_touch and touch.move != Vector2.ZERO:
		input_dir = touch.move
	aim_assist.update(self, delta, by_touch and input_dir != Vector2.ZERO)
	var direction := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
	var speed := BACKWARD_SPEED if input_dir.y > 0.0 else RUN_SPEED
	if by_touch and touch.move != Vector2.ZERO:
		# a stick has a middle: mostly sideways is a strafe at full speed, and a half-pushed stick walks
		speed = (BACKWARD_SPEED if input_dir.y > 0.5 * input_dir.length() else RUN_SPEED) * minf(1.0, input_dir.length())
	Moves.step(self, direction * speed, delta, MoveInput.roll_pressed(touch), MoveInput.crouch_held(touch)) # step_movement plus roll, mantle, crouch

## Fires along the crosshair ray (PRD Section 3.2); aiming down sights tightens the cone
func attempt_shoot() -> void:
	if not current_weapon or not current_weapon.can_fire() or Moves.blocks_fire(self): # no round mid-roll or mid-climb
		return
	var ray := camera_pivot.aim_ray(global_position + Vector3(0.0, aim_height, 0.0))
	gun_side = camera_pivot.shoulder_side # R3: the round leaves the side the view is over (ShotLine.gun_point)
	fire_weapon(ray[0], ray[1], current_spread_scale())

func current_spread_scale() -> float:
	if not current_weapon:
		return 1.0
	return lerpf(1.0, current_weapon.stats.ads_spread_scale, camera_pivot.aim_blend)

class_name BaseCharacter
extends CharacterBody3D
# A Trooper: the rules of one unit (movement, weapons, abilities, burn, death). The human player and the
# bots are the same body; Player feeds it from the keyboard, BotBrain from its state machine.
# How it looks and sounds is CharacterVisual's job (the CharacterModel child).

enum Team { BLUE, RED }

signal ability_bandage_used()
signal ability_blazing_used()
signal weapon_switched(weapon_name: String)
signal jumped()
signal landed(fall_speed: float)
## This unit's shot damaged an enemy (drives the player's hit marker)
signal enemy_hit(is_headshot: bool)
signal respawned()

@export var team: Team = Team.BLUE
@export var character_name: String = "Trooper"

# Movement (PRD Section 3.1)
const RUN_SPEED: float = 6.5
const BACKWARD_SPEED: float = 4.2
const JUMP_VELOCITY: float = 5.2
const GRAVITY: float = 9.8
const FALL_MULTIPLIER: float = 1.2 # arcade snappiness: applies on the way down only
const GROUND_ACCEL: float = 55.0
const GROUND_FRICTION: float = 60.0
const AIR_ACCEL: float = 18.0
const COYOTE_TIME: float = 0.1 # a jump still counts this long after running off a ledge
const JUMP_BUFFER_TIME: float = 0.12 # a jump pressed this long before landing fires on touchdown
const HARD_LANDING_SPEED: float = 6.0 # falls faster than this announce themselves (sound, camera dip)

# Abilities (PRD Section 3.3)
const BANDAGE_COOLDOWN: float = 14.0
const BANDAGE_TICKS: int = 6 # 3.0 s at one tick per 0.5 s
const BANDAGE_TICK_INTERVAL: float = 0.5
const BANDAGE_HEAL_PER_TICK: float = 40.0 / BANDAGE_TICKS # ~6.67 HP

const BLAZING_COOLDOWN: float = 20.0
const BLAZING_DURATION: float = 6.0
const BURN_TICKS: int = 6 # 3.0 s at one tick per 0.5 s
const BURN_DAMAGE_PER_SEC: float = 5.0
const BURN_TICK_INTERVAL: float = 0.5

const TEAM_LAYER := {Team.BLUE: 2, Team.RED: 4}
const DAMAGE_LABEL_HEIGHT: float = 2.0 # above the feet; used when a hit has no point of its own (a burn tick)

var bandage_cooldown_timer: float = 0.0
var bandage_ticks_remaining: int = 0
var bandage_tick_timer: float = 0.0
## A team perk (scripts/perks/): damage does not interrupt a running bandage
var bandage_holds_under_fire: bool = false

var blazing_cooldown_timer: float = 0.0
var blazing_active_timer: float = 0.0

# Burn status debuff received
var burn_ticks_remaining: int = 0
var burn_tick_timer: float = 0.0
var burn_attacker: Node = null

## The role's pace on the ground (walk and sprint), set at spawn (scripts/roles/role_body.gd, D20)
var move_scale: float = 1.0
## Feature kits: what a kit effect does to this body now (Boarding Party, Pepper Pot; KitAbilities.step sets them)
var kit_move_scale: float = 1.0
var kit_spread_scale: float = 1.0
## Role wave, contract 2: true while the unit is staggered (KitAbilities sets it each physics frame from RoleState.stagger_left; a plain flag: this script must not name KitAbilities, the load would loop through the unit's own scene)
var kit_no_fire: bool = false
var weapons: Array[WeaponBase] = []
var current_weapon_index: int = 0
var current_weapon: WeaponBase = null

## Where a bot aims on this unit, above its feet (centre of mass; set from the skin)
var aim_height: float = 0.95
## The centre of this unit's head hit box, above its feet (set from the skin)
var head_height: float = 1.55
## Crouched more than half way (scripts/moves/crouch.gd sets it; RoleCombat.is_crouched reads it, D20)
var crouching: bool = false
## R3: the side the round leaves from (ShotLine.gun_point): 1 right, -1 left. The player's rig sets it offline, the
## command online (NetSim.step); a bot keeps 1
var gun_side: float = 1.0
## The physics ids of this unit's hit boxes, for a bullet's exclusion list
var hit_box_rids: Array[RID] = []

var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _was_on_floor: bool = true
## The mule cart this unit sits on (scripts/vehicles/mule_cart.gd), or null. Untyped: the cart's class uses this one
var ride = null:
	set(value):
		ride = value
		SeatBoxes.sync(self) # seated: the boxes, aim heights and eye drop as the body sits (scripts/moves/seat_boxes.gd)

@onready var health_component: HealthComponent = $HealthComponent
@onready var weapon_holder: Node3D = get_node_or_null("WeaponHolder")
## The weapons hang under this node. The holder stays at the skin's mount; this one carries the look only (a
## skinned model's gun rides its chest: WeaponHold moves it). Aim, rays and damage never read it.
@onready var weapon_carry: Node3D = get_node_or_null("WeaponHolder/Carry")
@onready var visual: CharacterVisual = get_node_or_null("CharacterModel")
@onready var hit_boxes: Node3D = $HitBoxes

func _ready() -> void:
	collision_layer = TEAM_LAYER[team]
	for hit_box in hit_boxes.get_children():
		hit_box_rids.append((hit_box as HitBox).get_rid())
	health_component.damage_taken.connect(_on_damage_taken)
	health_component.died.connect(_on_died)
	setup_weapons()
	if visual:
		visual.attach(self)

## Sizes the hit boxes, the body capsule and the weapon mount to the model this unit wears.
## `height` is the model's measured height in metres; the skin gives the proportions.
func fit_body(skin: CharacterSkin, height: float) -> void:
	aim_height = skin.aim_height * height
	var head := hit_boxes.get_node("HeadHitBox") as HitBox
	head_height = skin.head_center * height
	head.position = Vector3(0.0, head_height, 0.0)
	((head.get_node("CollisionShape3D") as CollisionShape3D).shape as SphereShape3D).radius = skin.head_radius * height
	var torso := hit_boxes.get_node("TorsoHitBox") as HitBox
	torso.position = Vector3(0.0, skin.body_center * height, 0.0)
	((torso.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size = skin.body_size * height
	var body := $CollisionShape3D as CollisionShape3D
	var capsule := body.shape as CapsuleShape3D
	capsule.height = maxf(height, capsule.radius * 2.0 + 0.1)
	body.position = Vector3(0.0, capsule.height * 0.5, 0.0)
	if weapon_holder:
		weapon_holder.position = skin.weapon_mount

func setup_weapons() -> void:
	if not weapon_carry:
		return
	weapons.clear()
	for child in weapon_carry.get_children():
		if child is WeaponBase:
			weapons.append(child)
			child.visible = false
	if weapons.size() > 0:
		current_weapon_index = 0
		current_weapon = weapons[0]
		current_weapon.visible = true

func switch_weapon(index: int) -> void:
	if index < 0 or index >= weapons.size() or index == current_weapon_index:
		return
	if current_weapon and current_weapon.is_reloading:
		return
	_draw_weapon(index)

func _draw_weapon(index: int) -> void:
	if current_weapon:
		current_weapon.visible = false
	current_weapon_index = index
	current_weapon = weapons[index]
	current_weapon.visible = true
	weapon_switched.emit(current_weapon.weapon_name)

## Fires the drawn weapon along a ray and applies what follows from a hit (hit marker, burn).
## The one place a shot is taken, for the player and the bots alike.
func fire_weapon(origin: Vector3, direction: Vector3, spread_scale: float = 1.0) -> Dictionary:
	if not current_weapon or (ride != null and ride.blocks_fire(self)) or kit_no_fire: # a cart's driver holds the reins; a staggered unit cannot shoot (role wave, contract 2)
		return {"hit": false}
	SlipAway.end(self) # lane deadeye: a shot ends the Stealth (the knife is Knife.press, on its own key)
	var blazing := is_blazing_active()
	var shot := current_weapon.fire(origin, direction, blazing, self, spread_scale * kit_spread_scale)
	var target := shot.get("target") as BaseCharacter
	if target and target.team != team:
		enemy_hit.emit(shot.get("is_headshot", false))
		if blazing:
			target.apply_burn_debuff(self)
	return shot

func use_bandage() -> void:
	if bandage_cooldown_timer > 0.0 or health_component.is_dead or not can_bandage():
		return
	bandage_cooldown_timer = BANDAGE_COOLDOWN
	bandage_ticks_remaining = BANDAGE_TICKS
	bandage_tick_timer = BANDAGE_TICK_INTERVAL
	ability_bandage_used.emit()

## Feature kits: the Field Bandage is the Cook's own gadget now; a unit with no role (a unit test) keeps the old one
func can_bandage() -> bool:
	var role = _kit_role()
	return role == null or role.gadget == null or role.gadget.id == &"field_bandage"

## Feature kits: this unit's role has its own gadget and big moment on buttons 2 and 3 (no shared Bandage and Blazing)
func has_kit() -> bool:
	var role = _kit_role()
	return role != null and role.gadget != null

## Feature kits: the RoleDef this unit holds, untyped (naming Roles here closes a class cycle through the scene preloads)
func _kit_role():
	var s := get_node_or_null("RoleState")
	return s.get(&"role") if s else null

func use_blazing_barrel() -> void:
	if blazing_cooldown_timer > 0.0 or health_component.is_dead or _kit_role() != null: # feature kits: no shared Q
		return
	blazing_cooldown_timer = BLAZING_COOLDOWN
	blazing_active_timer = BLAZING_DURATION
	ability_blazing_used.emit()

func apply_burn_debuff(attacker: Node) -> void:
	burn_ticks_remaining = BURN_TICKS
	burn_tick_timer = BURN_TICK_INTERVAL
	burn_attacker = attacker

func is_blazing_active() -> bool:
	return blazing_active_timer > 0.0

func is_burning() -> bool:
	return burn_ticks_remaining > 0

func is_bandaging() -> bool:
	return bandage_ticks_remaining > 0

# True only for the human player's unit (Player overrides it)
func is_player_controlled() -> bool:
	return false

func _on_damage_taken(amount: float, is_headshot: bool, attacker: Node) -> void:
	# Damage numbers show only when the player is part of the exchange: ten units firing 10 rounds a second would bury the screen
	var source := attacker as BaseCharacter
	if is_player_controlled() or (source and source.is_player_controlled()):
		var at := health_component.last_hit_position
		if not at.is_finite():
			at = global_position + Vector3(0.0, DAMAGE_LABEL_HEIGHT, 0.0)
		if is_player_controlled() or not JuiceDealt.show(get_tree(), at, amount, is_headshot): FloatingDamageLabel.spawn(get_tree(), at, amount, is_headshot) # lane juice: a hit the player deals shows on the juice layer
	# PRD Section 3.3 Invariant: Combat damage resets healing tick progression!
	if bandage_ticks_remaining > 0 and not bandage_holds_under_fire:
		bandage_tick_timer = BANDAGE_TICK_INTERVAL

func _on_died(_killer: Node) -> void:
	set_physics_process(false)
	collision_layer = 0
	collision_mask = ShotSkin.unit_mask() # Environment only (the walk layer while a map is up: lane coverline)
	velocity = Vector3.ZERO

func process_abilities_and_buffs(delta: float) -> void:
	LifeRules.tick(self, delta) # regeneration and spawn protection (scripts/moves)
	if bandage_cooldown_timer > 0.0:
		bandage_cooldown_timer -= delta
	if blazing_cooldown_timer > 0.0:
		blazing_cooldown_timer -= delta
	if blazing_active_timer > 0.0:
		blazing_active_timer -= delta

	if bandage_ticks_remaining > 0:
		bandage_tick_timer -= delta
		if bandage_tick_timer <= 0.0:
			bandage_tick_timer += BANDAGE_TICK_INTERVAL
			bandage_ticks_remaining -= 1
			health_component.heal(BANDAGE_HEAL_PER_TICK)

	if burn_ticks_remaining > 0:
		burn_tick_timer -= delta
		if burn_tick_timer <= 0.0:
			burn_tick_timer += BURN_TICK_INTERVAL
			burn_ticks_remaining -= 1
			health_component.take_damage(BURN_DAMAGE_PER_SEC * BURN_TICK_INTERVAL, false, burn_attacker)

# A respawn starts a new life: no leftover heal, burn, buff, cooldown or half-empty magazine
func reset_for_respawn() -> void:
	bandage_cooldown_timer = 0.0
	bandage_ticks_remaining = 0
	bandage_tick_timer = 0.0
	blazing_cooldown_timer = 0.0
	blazing_active_timer = 0.0
	burn_ticks_remaining = 0
	burn_tick_timer = 0.0
	burn_attacker = null
	_coyote_timer = 0.0
	_jump_buffer_timer = 0.0
	for weapon in weapons:
		weapon.reset_state()
	if current_weapon_index != 0 and weapons.size() > 0:
		_draw_weapon(0)
	respawned.emit()

# ---- locomotion: one step, shared by the player and the bots ----

## Ask for a jump. It fires at once on the ground, within COYOTE_TIME of leaving a ledge, or on landing if the
## landing comes within JUMP_BUFFER_TIME.
func request_jump() -> void:
	_jump_buffer_timer = JUMP_BUFFER_TIME

## Advances the body one physics tick toward `wish_velocity` (horizontal, world space): gravity, jump,
## acceleration, slide.
func step_movement(wish_velocity: Vector3, delta: float) -> void:
	if ride != null and ride.carry(self, wish_velocity, delta): # on a mule cart's seat: the cart moves it
		return
	if is_on_floor():
		_coyote_timer = COYOTE_TIME
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)
	apply_gravity(delta)
	if _jump_buffer_timer > 0.0:
		_jump_buffer_timer -= delta
		if _coyote_timer > 0.0:
			velocity.y = JUMP_VELOCITY
			_coyote_timer = 0.0
			_jump_buffer_timer = 0.0
			jumped.emit()
	accelerate_horizontal(wish_velocity * move_scale * kit_move_scale, delta)
	var fall_speed := -velocity.y
	BotCost.slide(self) # move_and_slide, with the slope's doubled tests removed (scripts/botcost/bot_cost.gd)
	var on_floor := is_on_floor()
	if on_floor and not _was_on_floor and fall_speed >= HARD_LANDING_SPEED:
		landed.emit(fall_speed)
	_was_on_floor = on_floor

func apply_gravity(delta: float) -> void:
	if is_on_floor():
		return
	velocity.y -= GRAVITY * (FALL_MULTIPLIER if velocity.y < 0.0 else 1.0) * delta

# Move horizontal velocity toward wish_velocity: snappy on the ground, a looser grip in the air
func accelerate_horizontal(wish_velocity: Vector3, delta: float) -> void:
	var rate := AIR_ACCEL
	if is_on_floor():
		rate = GROUND_ACCEL if wish_velocity.length_squared() > 0.0 else GROUND_FRICTION
	var top := maxf(Vector2(velocity.x, velocity.z).length(), Vector2(wish_velocity.x, wish_velocity.z).length())
	velocity.x = move_toward(velocity.x, wish_velocity.x, rate * delta)
	velocity.z = move_toward(velocity.z, wish_velocity.z, rate * delta)
	var h := Vector2(velocity.x, velocity.z).limit_length(top) # per axis, a turn would overshoot both speeds (speed fuzz)
	velocity.x = h.x
	velocity.z = h.y

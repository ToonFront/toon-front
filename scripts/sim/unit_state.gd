class_name UnitState
extends RefCounted
# One unit's visible state as plain data, and back. The replay records it 20 times a second and plays it back; the
# network sends it to clients. Both sides use exactly these two functions, so a puppet looks the same whichever
# way its state arrived.
#
#   capture(unit) -> {
#     id: int (meta "unit_id", -1 when the unit has none), team: int, name: String,
#     pos: Vector3 (feet, world), yaw: float (rotation.y), pitch: float (aim, radians, + = up),
#     vel: Vector3, hp: float, alive: bool, weapon: int (index), ammo: int, reloading: bool,
#     floor: bool (standing on something), burning: bool, bandaging: bool }
#   apply(unit, state)   any subset of those keys; the unit becomes a puppet (no AI, no physics of its own)
#
# Untyped on purpose: the unit is a BaseCharacter, but naming the class here would make a load cycle for the
# scripts that BaseCharacter itself loads.

const META_ID := &"unit_id"
const META_PUPPET := &"puppet"
const META_PITCH := &"aim_pitch"
const EYE_HEIGHT: float = 1.4 # BotBrain.EYE_HEIGHT: where a bot looks from

static func capture(unit) -> Dictionary:
	var weapon = unit.current_weapon
	var health = unit.health_component
	return {
		"id": int(unit.get_meta(META_ID, -1)),
		"team": int(unit.team),
		"name": String(unit.character_name),
		"pos": unit.global_position,
		"yaw": unit.rotation.y,
		"pitch": aim_pitch(unit),
		"vel": unit.velocity,
		"hp": float(health.current_hp),
		"alive": not health.is_dead,
		"weapon": int(unit.current_weapon_index),
		"ammo": int(weapon.current_ammo) if weapon else 0,
		"reloading": bool(weapon.is_reloading) if weapon else false,
		"floor": unit.is_on_floor(),
		"burning": unit.is_burning(),
		"bandaging": unit.is_bandaging(),
	}

## Where the unit points its gun, up or down, in radians: the player's camera pitch, a fighting bot's line to its
## target's aim point, else what a puppet was last told
static func aim_pitch(unit) -> float:
	var pivot = unit.get("camera_pivot")
	if pivot is Node3D:
		return (pivot as Node3D).rotation.x
	var brain = unit.get_node_or_null("BotBrain")
	if brain and brain.is_physics_processing():
		var target = brain.current_target
		if is_instance_valid(target) and not target.health_component.is_dead:
			var eye: Vector3 = unit.global_position + Vector3(0.0, EYE_HEIGHT, 0.0)
			var aim: Vector3 = target.global_position + Vector3(0.0, target.aim_height, 0.0)
			return atan2(aim.y - eye.y, Vector2(aim.x - eye.x, aim.z - eye.z).length())
		return 0.0
	return float(unit.get_meta(META_PITCH, 0.0))

## Stops the unit's own logic once: no AI, no physics step, no input. Its body, hit boxes and signals stay.
static func make_puppet(unit) -> void:
	if unit.has_meta(META_PUPPET):
		return
	unit.set_meta(META_PUPPET, true)
	var brain = unit.get_node_or_null("BotBrain")
	if brain:
		brain.set_physics_process(false)
		brain.process_mode = Node.PROCESS_MODE_DISABLED
	unit.set_physics_process(false)
	unit.set_process_unhandled_input(false)
	unit.set_process_input(false)

static func is_puppet(unit) -> bool:
	return unit.has_meta(META_PUPPET)

static func apply(unit, state: Dictionary) -> void:
	make_puppet(unit)
	var health = unit.health_component
	if state.has("alive"):
		var alive: bool = state["alive"]
		if alive and health.is_dead:
			# a new life: the body stands up, the hands take the gun, the weapons are fresh
			health.is_dead = false
			health.current_hp = health.max_hp
			unit.reset_for_respawn()
		elif not alive and not health.is_dead:
			health.current_hp = 0.0
			health.is_dead = true
			health.died.emit(state.get("killer", null))
	if state.has("hp") and not health.is_dead and absf(health.current_hp - float(state["hp"])) > 0.001:
		health.current_hp = float(state["hp"])
		health.health_changed.emit(health.current_hp, health.max_hp)
	if state.has("pos"):
		unit.global_position = state["pos"]
	if state.has("yaw"):
		unit.rotation.y = float(state["yaw"])
	if state.has("pitch"):
		var pitch := float(state["pitch"])
		unit.set_meta(META_PITCH, pitch)
		var pivot = unit.get("camera_pivot")
		if pivot is Node3D:
			(pivot as Node3D).rotation.x = pitch
	if state.has("vel"):
		unit.velocity = state["vel"] # the visual picks the clip (walk, strafe, back) and the steps from it
	if state.has("floor") and not health.is_dead:
		_settle(unit, bool(state["floor"]))
	if state.has("weapon"):
		var index := int(state["weapon"])
		if index != unit.current_weapon_index and index >= 0 and index < unit.weapons.size():
			if unit.current_weapon:
				unit.current_weapon.is_reloading = false
			unit._draw_weapon(index)
	var weapon = unit.current_weapon
	if weapon:
		if state.has("ammo") and weapon.current_ammo != int(state["ammo"]):
			weapon.current_ammo = int(state["ammo"])
			weapon.ammo_changed.emit(weapon.current_ammo, weapon.stats.magazine_size)
		if state.has("reloading"):
			var reloading: bool = state["reloading"]
			if reloading and not weapon.is_reloading:
				weapon.is_reloading = true
				weapon.reload_timer = weapon.stats.reload_time
				weapon.reload_started.emit() # the hands play the reload
			elif not reloading and weapon.is_reloading:
				weapon.is_reloading = false
				weapon.reload_finished.emit()
	if state.has("burning"):
		unit.burn_ticks_remaining = 1 if state["burning"] else 0
	if state.has("bandaging"):
		unit.bandage_ticks_remaining = 1 if state["bandaging"] else 0

# is_on_floor() is what the last move_and_slide found. A puppet never moves itself, so when the state's answer
# differs it takes one tiny step down (or up) to let the body find out, and goes back to where it was told to be.
static func _settle(unit, on_floor: bool) -> void:
	if unit.is_on_floor() == on_floor:
		return
	var at: Vector3 = unit.global_position
	var keep: Vector3 = unit.velocity
	unit.velocity = Vector3(0.0, -6.0 if on_floor else 6.0, 0.0)
	unit.move_and_slide()
	unit.global_position = at
	unit.velocity = keep

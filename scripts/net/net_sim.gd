class_name NetSim
extends RefCounted
# The step one input command makes, run alike by the client (prediction) and the server (authority).
# It is Player._physics_process with the keyboard replaced by a NetCmd: the same verbs (switch_weapon,
# start_reload, the abilities, process_weapon, fire_weapon, request_jump, step_movement) in the same order, so
# the same commands from the same state give the same body on both ends.

## What a seat carries from one command to the next that is not on the unit
class Seat extends RefCounted:
	## 0 = hip, 1 = aimed: the cone of fire narrows as the sights come up (CameraRig.aim_blend, per command)
	var ads_blend: float = 0.0
	## Seeds the spread of a shot from the command's sequence number: both ends draw the same cone offset
	var spread := RandomNumberGenerator.new()

## Runs one command on `unit`. `abilities`: the server owns the bandage and the barrel, the client only shows them.
## Returns the shot fired (WeaponBase.fire's Dictionary plus "origin" and "dir"), or {} when none was.
static func step(unit: BaseCharacter, cmd: NetCmd, seat: Seat, delta: float, abilities: bool) -> Dictionary:
	if unit.health_component.is_dead:
		return {}
	unit.rotation.y = cmd.yaw
	unit.gun_side = -1.0 if cmd.left_shoulder else 1.0 # R3: ray 2 leaves the side the client's view is over
	if cmd.has(NetCmd.JUMP):
		unit.request_jump()
	if cmd.weapon != NetCmd.NO_SWITCH:
		unit.switch_weapon(cmd.weapon)
	if cmd.has(NetCmd.RELOAD) and unit.current_weapon:
		unit.current_weapon.start_reload()
	if abilities:
		if cmd.has(NetCmd.BANDAGE):
			unit.use_bandage()
		elif cmd.has(NetCmd.BLAZING):
			unit.use_blazing_barrel()
		if cmd.act(NetCmd.TOOL):
			RoleNet.use_tool(unit, cmd) # button 1, the role's tool (scripts/roles/)
		if cmd.act(NetCmd.KIT_2):
			RoleNet.use_gadget(unit, cmd) # button 2 (E), the role's gadget (feature kits)
		elif cmd.act(NetCmd.KIT_3):
			RoleNet.use_moment(unit, cmd) # button 3 (Q), the role's big moment (feature kits)
		if cmd.act(NetCmd.USE):
			CartDepot.use(unit) # on or off the mule cart, a keg (scripts/vehicles/cart_depot.gd)
	seat.ads_blend = move_toward(seat.ads_blend, 1.0 if cmd.has(NetCmd.ADS) else 0.0, delta / CameraRig.ADS_BLEND_SECONDS)
	RifleCharge.step(unit, cmd.has(NetCmd.ADS), delta) # lane deadeye: the Long Rifle charges while the ADS bit is held

	var shot := {}
	if abilities and cmd.act(NetCmd.KIT_1):
		shot = Knife.press(unit, cmd.aim_direction()) # lane deadeye: the Corsair's knife; a stab is this tick's shot (scripts/roles/kit/knife.gd)
	if abilities: shot = CutlassRun.net_tick(unit, cmd.has(NetCmd.FIRE_PRESSED), cmd.aim_direction(), shot) # lane cutlass: FIRE lunges in the Q's run; an arrival is this tick's shot
	var weapon := unit.current_weapon
	if weapon:
		var held := cmd.has(NetCmd.FIRE_HELD)
		weapon.sim_tick = cmd.seq - 1 # the weapon's clock is the command number on both ends (the first-round pause)
		weapon.process_weapon(delta, held)
		if held and (weapon.stats.is_automatic or cmd.has(NetCmd.FIRE_PRESSED)) and weapon.can_fire() and not Moves.blocks_fire(unit):
			seat.spread.seed = cmd.seq * 2654435761 + 97
			weapon.spread_rng = seat.spread
			var origin := unit.global_position + cmd.origin_offset
			var dir := cmd.aim_direction()
			shot = unit.fire_weapon(origin, dir, lerpf(1.0, weapon.stats.ads_spread_scale, seat.ads_blend))
			shot["origin"] = origin
			shot["dir"] = dir
	_move(unit, cmd, delta)
	return shot

## The movement half alone, for replaying commands the server has not confirmed yet (no shot is fired twice)
static func replay_move(unit: BaseCharacter, cmd: NetCmd, delta: float) -> void:
	if unit.health_component.is_dead:
		return
	unit.rotation.y = cmd.yaw
	if cmd.has(NetCmd.JUMP):
		unit.request_jump()
	_move(unit, cmd, delta)

# Locomotion relative to where the body faces: keys walk at full speed (backwards slower), a stick by its length
static func _move(unit: BaseCharacter, cmd: NetCmd, delta: float) -> void:
	var input_dir := cmd.move
	var direction := (unit.transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
	var speed := BaseCharacter.BACKWARD_SPEED if input_dir.y > 0.0 else BaseCharacter.RUN_SPEED
	if cmd.has(NetCmd.ANALOG) and input_dir != Vector2.ZERO:
		speed = (BaseCharacter.BACKWARD_SPEED if input_dir.y > 0.5 * input_dir.length() else BaseCharacter.RUN_SPEED) * minf(1.0, input_dir.length())
	Moves.step(unit, direction * speed, delta, cmd.act(NetCmd.ROLL), cmd.act(NetCmd.CROUCH)) # roll, mantle and crouch ride the same step (scripts/moves)

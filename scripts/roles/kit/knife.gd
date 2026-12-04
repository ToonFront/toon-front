class_name Knife
extends RefCounted
# Lane deadeye, main's ruling D-8 (2026-12-02: "the knife is half the role"): the Corsair's knife, at any
# time, on its own key (action `melee`). A stab reaches the nearest foe within REACH_M in front (FRONT_HALF_DEG of the
# flat aim): FRONT damage, or a KO inside the foe's back BACK_ARC_DEG. The back stab is the second named exception to
# the one-shot rule (GAME_DESIGN 7.1, RoleCombat.MIN_HEALTH) beside the Long Rifle's full-charge head shot; the mark's
# 1.15x on the front stab stops at 79 (SpotBoard.mark_damage, through HealthComponent.take_damage).
# Out of the Stealth (SlipAway) the stab is a LUNGE: LUNGE_REACH_M of reach and a short dash to the foe. Every stab
# ends the Stealth, rests the weapon in the hand and waits COOLDOWN_S (a miss too).
# State follows RoleState's convention: `stab_left` and `lunge_push`, counted in KitAbilities.step (step() here).
# Server authoritative: the press rides NetCmd.KIT_1 (a bit the protocol already had, unused until now); NetSim.step
# runs it and returns the stab as that tick's shot, so the hit reaches the client like a round's. Clients see the
# stab as the effect `stab` (EV_FX by name, ruling R-1).
# Names no Roles / RoleState / BotBrain (duck-typed like SlipAway).

const ROLE := &"lookout"
const ACTION := &"melee"
## T: beside R and F under the index finger. Main's ruling named V, but V is the shoulder swap (MoveInput): asked.
const KEY_DEFAULT := KEY_T
const REACH_M: float = 2.2
const LUNGE_REACH_M: float = 3.5
const FRONT: float = 60.0
## A back stab sends this many times the foe's health: a damage hook that shrinks a hit to half or more (lane moments'
## Boarding Party guard, 0.7x) cannot save his back (main's ruling D-15). A front stab sends FRONT and takes the guard.
const KO_OVER: float = 2.0
const BACK_ARC_DEG: float = 120.0
## "In front": the foe within this half angle of the flat aim
const FRONT_HALF_DEG: float = 60.0
const HEIGHT_M: float = 1.6
const COOLDOWN_S: float = 0.6
## The lunge's dash: toward the foe at this pace, to stop this far from him. 1.0 m made the near duel (start 1-8 m) a 0.70
## win for the Corsair (bar 0.45-0.60, D-10): the Boarder is blind beyond 6 m, so two starts in seven are free; a lunge that
## stops at 1.7 m leaves the foe the gun's full range of him (measured .runs/sweep_all.log: stop 1.0 -> 0.70, 1.5 -> 0.585, 2.0 -> 0.455).
const LUNGE_SPEED: float = 16.0
const LUNGE_STOP_M: float = 1.7
const FX := &"stab"
const FX_SECONDS: float = 0.3

static func ensure_action() -> void:
	if InputMap.has_action(ACTION):
		return
	InputMap.add_action(ACTION)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_DEFAULT
	InputMap.action_add_event(ACTION, key)

static func _state(unit: Node) -> Node:
	return unit.get_node_or_null(^"RoleState") if unit and is_instance_valid(unit) else null

## Whether `unit` carries the knife (the role `lookout`, shown as the Corsair)
static func carries(unit: Node) -> bool:
	var state := _state(unit)
	var role: Variant = state.get(&"role") if state else null
	return role != null and role.get(&"id") == ROLE

## Seconds until `unit` may stab again (0: ready)
static func ready_in(unit: Node) -> float:
	var state := _state(unit)
	var v: Variant = state.get(&"stab_left") if state else null
	return maxf(0.0, float(v)) if v != null else 0.0

## The local player pressed the knife key this frame (NetClient sets NetCmd.KIT_1 from it)
static func pressed(player: BaseCharacter) -> bool:
	ensure_action()
	return Input.is_action_just_pressed(ACTION) and carries(player) and player.call(&"has_mouse_focus") == true

## RoleLayer, each physics frame of the living local player: offline the press stabs here; online NetClient sends it
static func tick_player(player: BaseCharacter, direction: Vector3) -> void:
	CutlassRun.tick_player(player, direction) # lane cutlass: FIRE lunges in the Q's run (offline)
	if pressed(player) and not (player.get(&"net_driver") as Callable).is_valid():
		press(player, direction)

## Whether `attacker_at` is in the back arc of `foe` (flat)
static func from_behind(foe: Node3D, attacker_at: Vector3) -> bool:
	var to := attacker_at - foe.global_position
	var flat := Vector3(to.x, 0.0, to.z)
	if flat.length() < 0.001:
		return false
	var facing := -foe.global_basis.z
	return Vector3(facing.x, 0.0, facing.z).normalized().dot(flat.normalized()) <= -cos(deg_to_rad(BACK_ARC_DEG * 0.5))

## The foe a stab of `unit` along `direction` reaches within `reach` (the nearest one), or null
static func target(unit: BaseCharacter, direction: Vector3, reach: float) -> BaseCharacter:
	var aim := Vector3(direction.x, 0.0, direction.z)
	if aim.length() < 0.001:
		aim = -unit.global_basis.z
	aim = aim.normalized()
	var best: BaseCharacter = null
	var best_d := reach
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var foe := node as BaseCharacter
		if foe == null or foe == unit or foe.team == unit.team or foe.health_component.is_dead:
			continue
		var to := foe.global_position - unit.global_position
		var flat := Vector3(to.x, 0.0, to.z)
		var d := flat.length()
		if d > best_d or absf(to.y) > HEIGHT_M or (d > 0.001 and aim.dot(flat / d) < cos(deg_to_rad(FRONT_HALF_DEG))):
			continue
		best = foe
		best_d = d
	return best

## The knife key of `unit` along `direction`, offline and on the server. {}: no stab (no knife, not ready, dead, on a
## ride, in a roll). Else the stab in the shape of WeaponBase.fire's result plus `stab`, `lunge`, `from_behind`.
static func press(unit: BaseCharacter, direction: Vector3) -> Dictionary:
	if CutlassRun.running(unit): return CutlassRun.knife(unit, direction) # lane cutlass: in the Q's run the knife key lunges
	var state := _state(unit)
	if state == null or not carries(unit) or ready_in(unit) > 0.0 or unit.health_component.is_dead:
		return {}
	if (unit.ride != null and unit.ride.blocks_fire(unit)) or Moves.blocks_fire(unit) or state.get(&"pull") != null:
		return {}
	var lunge := SlipAway.cloaked(unit)
	SlipAway.end(unit)
	state.set(&"stab_left", COOLDOWN_S)
	state.set(&"lunge_push", Vector3.ZERO)
	if unit.current_weapon:
		unit.current_weapon.fire_cooldown = maxf(unit.current_weapon.fire_cooldown, COOLDOWN_S)
	KitFx.mark(unit, FX, FX_SECONDS)
	var foe := target(unit, direction, LUNGE_REACH_M if lunge else REACH_M)
	if foe == null:
		return {"hit": false, "stab": true, "lunge": false, "from_behind": false}
	var to := foe.global_position - unit.global_position
	var flat := Vector3(to.x, 0.0, to.z)
	var dashed := lunge and flat.length() > LUNGE_STOP_M
	if dashed:
		state.set(&"lunge_push", flat.normalized() * (flat.length() - LUNGE_STOP_M))
	var hc := foe.health_component
	var back := from_behind(foe, unit.global_position)
	var before: float = hc.current_hp
	hc.take_damage(maxf(hc.max_hp, hc.current_hp) * KO_OVER if back else FRONT, false, unit)
	unit.enemy_hit.emit(false)
	return {"hit": true, "position": foe.global_position + Vector3(0.0, 1.1, 0.0), "is_headshot": false, "damage": before - hc.current_hp,
		"target": foe, "stab": true, "lunge": dashed, "from_behind": back}

## KitAbilities.step, each tick: the stab's wait runs down, and a lunge in flight moves the body
static func step(state: Node, delta: float) -> void:
	var left: float = state.get(&"stab_left")
	if left > 0.0:
		state.set(&"stab_left", left - delta if left - delta > 0.0005 else 0.0) # 36 float steps of 1/60 do not sum to 0.6
	var push: Vector3 = state.get(&"lunge_push")
	if push == Vector3.ZERO:
		return
	var unit: BaseCharacter = state.get(&"unit")
	var stride := minf(LUNGE_SPEED * delta, push.length())
	var col := unit.move_and_collide(push.normalized() * stride)
	push -= push.normalized() * stride
	state.set(&"lunge_push", Vector3.ZERO if push.length() < 0.001 or col != null else push)

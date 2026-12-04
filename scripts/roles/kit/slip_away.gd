class_name SlipAway
extends RefCounted
# Lane deadeye, main's ruling D-9 (shown as "Stealth"; the id stays `slip_away`): E. Up to SECONDS unseen: a foe
# farther than HIDE_BEYOND_M cannot see the Corsair (a bot loses him as a target: BotBrain.has_line_of_sight asks
# hidden_from; a human sees a faint shimmer: CloakVeil), and he moves PACE times as fast. The first shot or stab ends
# it (BaseCharacter.fire_weapon and Knife.press call end()). A stab out of it is a lunge (scripts/roles/kit/knife.gd).
# The state follows RoleState's convention (`cloak_left`, counted down in KitAbilities.step, which calls step() here).
# Server authoritative: the rule runs where the sim runs. Clients get the `cloak` effect by EV_FX (renewed while it
# runs, like the glint); RoleNet sets the client's cloak_left from it so that the own pace is predicted.
# BaseCharacter.fire_weapon reaches this file: it names no scene-heavy class (not Roles, not RoleState, not BotBrain).

const SECONDS: float = 6.0
const HIDE_BEYOND_M: float = 6.0
const PACE: float = 1.2
const FX := &"cloak"
const FX_SECONDS: float = 0.3

static func _state(unit: Node) -> Node:
	return unit.get_node_or_null(^"RoleState") if unit and is_instance_valid(unit) else null

## Seconds of cloak left on `unit` (0: none)
static func left(unit: Node) -> float:
	var state := _state(unit)
	var v: Variant = state.get(&"cloak_left") if state else null
	return float(v) if v != null else 0.0

static func cloaked(unit: Node) -> bool:
	return left(unit) > 0.0

## KitAbilities.use_gadget: the cloak starts
static func start(state: Node) -> bool:
	state.set(&"cloak_left", SECONDS)
	KitFx.mark(state.get(&"unit"), FX, FX_SECONDS)
	return true

## KitAbilities.step, each tick while the cloak runs (after the countdown): keeps the effect up
static func step(state: Node) -> void:
	KitFx.mark(state.get(&"unit"), FX, FX_SECONDS)

static func end(unit: Node) -> void:
	var state := _state(unit)
	if state:
		state.set(&"cloak_left", 0.0)

## Whether `viewer_at` (a foe's eyes) cannot see `unit`: cloaked and farther than HIDE_BEYOND_M
static func hidden_from(unit: Node3D, viewer_at: Vector3) -> bool:
	return cloaked(unit) and unit.global_position.distance_to(viewer_at) > HIDE_BEYOND_M

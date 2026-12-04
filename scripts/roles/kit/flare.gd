class_name Flare
extends Node3D
# Lane deadeye, main's ruling D-11: the Corsair's big moment (Q), shown as "Blackout" (the id stays `flare`, the class
# and its group keep their names: the wire kind RoleNet.KIND_FLARE is the same). A smoke flare thrown at the crosshair
# (KitAbilities.FLARE_RANGE at most). THE CALL comes first (BigMoment.call_out: both teams get the ring), the smoke
# stands up KitAbilities.FLARE_WINDUP later and stays FLARE_SECONDS, FLARE_RADIUS wide. While it stands:
#   a foe inside     cannot use his tool, gadget or Q (RoleState asks locks(); the cell says COUNTER) and is spotted
#                    for the Corsair's team each SPOT_EVERY (a spot, never a mark: no 1.15x)
#   the own team     inside is unseen by a foe farther than HIDE_BEYOND_M (BotBrain.has_line_of_sight asks hides();
#                    a human foe gets the smoke and the faded bodies: BlackoutSmoke)
# The named counter is to leave the ring during the wind-up. The rule runs where the sim runs (offline, the server);
# a net client's copy (shown_only) is the look.

const GROUP := &"kit_flares"
## The canister's flight from the hand to the landing point (inside the wind-up)
const FLIGHT: float = 0.8
const SPOT_EVERY: float = 0.5
const SPOT_SECONDS: float = 1.0
const HIDE_BEYOND_M: float = 4.0
const COUNTER := "Leave the smoke"
const ID := &"flare"

var team: int = 0
var by: BaseCharacter = null
var shown_only: bool = false
var age: float = 0.0
var start: Vector3 = Vector3.ZERO
var land: Vector3 = Vector3.ZERO
## The smoke stands (the wind-up is over)
var lit: bool = false
## Foes spotted so far, each once (the tests read it)
var spotted: int = 0
var _seen: Dictionary = {}
var _next_spot: float = 0.0
var _light: OmniLight3D = null

## The Q: the call and the area record (contract 1), then the canister. Offline and on the server.
static func blackout(unit: BaseCharacter, at: Vector3) -> Flare:
	var m := BigMoment.open(unit, ID, at, KitAbilities.FLARE_RADIUS, KitAbilities.FLARE_WINDUP, KitAbilities.FLARE_SECONDS)
	if m: # DEFS flare follows the Cutlass Run's shooter now; the parked Blackout's smoke stays where it lands
		m.follow = null
	return fire(unit, at)

## The canister and its smoke alone (a net client's copy; tools/snapshot_kits.gd)
static func fire(unit: BaseCharacter, at: Vector3) -> Flare:
	var f := Flare.new()
	f.team = unit.team
	f.by = unit
	f.start = unit.global_position + Vector3(0.0, 1.6, 0.0)
	f.land = at
	f.name = "Flare"
	unit.get_parent().add_child(f)
	f.global_position = at
	return f

## A foe's standing Blackout covers `unit`: its tool, gadget and Q refuse
static func locks(unit: BaseCharacter) -> bool:
	if unit == null or not unit.is_inside_tree():
		return false
	if BigMoment.foe_live(unit.get_tree(), ID, unit.global_position, unit.team): # the foe question (D-17), not live(): that is the caller's team
		return true
	for node in unit.get_tree().get_nodes_in_group(GROUP): # a net client has the shown copy, not the record
		var f := node as Flare
		if f and f.shown_only and f.lit and f.team != unit.team and f.inside(unit.global_position):
			return true
	return false

## `target` stands in its own team's Blackout and the foe `viewer` is farther than HIDE_BEYOND_M: unseen
static func hides(target: BaseCharacter, viewer: BaseCharacter) -> bool:
	if target == null or viewer == null or target.team == viewer.team or not target.is_inside_tree():
		return false
	return target.global_position.distance_to(viewer.global_position) > HIDE_BEYOND_M and BigMoment.live(target.get_tree(), ID, target.global_position, target.team)

func inside(pos: Vector3) -> bool:
	return Vector2(pos.x - land.x, pos.z - land.z).length() <= KitAbilities.FLARE_RADIUS

func _ready() -> void:
	add_to_group(GROUP)
	_next_spot = KitAbilities.FLARE_WINDUP
	if not KitFx.draws():
		return # a headless engine (server, sims, tests) builds no look
	add_child(BlackoutSmoke.new())
	if LampLook.flare_light_free(get_tree()): # lane lamps: one flare light at a time. The canister burns in the wind-up.
		_light = OmniLight3D.new()
		_light.light_color = Color("ffd98a") # kit.PALETTE glass_warm
		_light.omni_attenuation = 0.0
		_light.omni_range = LampLook.FLARE_RANGE
		_light.shadow_enabled = false
		_light.light_energy = 0.0
		_light.position = Vector3(0.0, 0.6, 0.0)
		_light.add_to_group(LampLook.FLARE_GROUP)
		add_child(_light)

func _physics_process(delta: float) -> void:
	age += delta
	if age < KitAbilities.FLARE_WINDUP - 0.0005:
		if _light:
			_light.light_energy = LampLook.FLARE_ENERGY * clampf((age - FLIGHT) / 0.2, 0.0, 1.0)
		return
	if _light:
		_light.queue_free()
		_light = null
	if age >= KitAbilities.FLARE_WINDUP + KitAbilities.FLARE_SECONDS - 0.0005:
		queue_free()
		return
	lit = true
	if shown_only or age < _next_spot - 0.0005:
		return
	_next_spot += SPOT_EVERY
	var board := SpotBoard.of(get_tree())
	for node in get_tree().get_nodes_in_group("characters"):
		var foe := node as BaseCharacter
		if foe == null or foe.team == team or foe.health_component.is_dead or not inside(foe.global_position):
			continue
		board.spot(foe, team, SPOT_SECONDS, null)
		KitFx.mark(foe, &"spot", SPOT_SECONDS)
		if not _seen.has(foe):
			_seen[foe] = true
			spotted += 1

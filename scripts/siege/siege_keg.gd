class_name SiegeKeg
extends Node3D
# A powder keg carried to the crew's flag (GAME_DESIGN 9.3). The Director makes an enemy a carrier (SiegeCarriers):
# this node rides on the carrier and keeps its state. The carrier walks at half speed and fires its sidearm on the way.
# Every STEP_SECONDS carried it gains a step: ARMOUR (+ARMOUR_HP of health), then REGEN (REGEN_HPS a second), then
# DOUBLE (its hits land twice: SiegeCarriers mirrors each one; the sidearm doubled still never one-shots, D20).
# Inside the flag's zone the keg takes the flag (one flag; three lost flags lose the wave, SiegeRun). The keg is gone
# when its carrier goes down or when it took its flag; the carrier's health goes back to its own.
# The boss carries the great keg: BOSS_HP_SCALE times the health, and armour from the start.

signal flag_taken(flag: CapturePoint)

const NODE := &"SiegeKeg"
const SPEED_SCALE := 0.5
const STEP_SECONDS := 15.0
const ARMOUR_HP := 50.0
const REGEN_HPS := 4.0
const BOSS_HP_SCALE := 3.0
enum Step { NONE, ARMOUR, REGEN, DOUBLE }

var unit: BaseCharacter = null
var target: CapturePoint = null
var step: int = Step.NONE
var carried: float = 0.0
var boss: bool = false
var _base_max: float = 0.0

static func of(body: Node) -> SiegeKeg:
	return body.get_node_or_null(NodePath(NODE)) as SiegeKeg if body else null

## The kegs carried on the field now (a keg leaves its carrier when it goes down or has taken its flag)
static func up(units: Array) -> int:
	return units.filter(func(u: Node) -> bool: return of(u) != null).size()

## Puts a keg on `carrier`, bound for `flag`
static func give(carrier: BaseCharacter, flag: CapturePoint, is_boss: bool) -> SiegeKeg:
	var old := of(carrier)
	if old:
		old.drop()
	var keg := SiegeKeg.new()
	keg.name = NODE
	keg.unit = carrier
	keg.target = flag
	keg.boss = is_boss
	carrier.add_child(keg)
	keg.position = Vector3(0.0, 1.0, -0.45) # held in front, chest high
	keg.add_child(SiegeKit.keg(is_boss))
	var hc := carrier.health_component
	keg._base_max = hc.max_hp
	if is_boss:
		hc.max_hp *= BOSS_HP_SCALE
		hc.current_hp = hc.max_hp
		keg._step_up()
	return keg

func _physics_process(delta: float) -> void:
	if unit == null or unit.health_component.is_dead:
		return
	carried += delta
	if step < Step.DOUBLE and carried >= (step + (0 if boss else 1)) * STEP_SECONDS and carried > 0.0:
		_step_up()
	var hc := unit.health_component
	if step >= Step.REGEN and hc.current_hp < hc.max_hp:
		hc.current_hp = minf(hc.max_hp, hc.current_hp + REGEN_HPS * delta)
		hc.health_changed.emit(hc.current_hp, hc.max_hp)
	if target and target.current_owner == CapturePoint.OwnerTeam.BLUE and SiegeKeg.flat(unit.global_position, target.global_position) <= CapturePoint.CAPTURE_RADIUS:
		var flag := target
		var old := flag.current_owner
		flag.current_owner = CapturePoint.OwnerTeam.RED
		flag.capture_progress = -100.0
		flag.update_visuals()
		# the take is the flag's normal ownership change (as a capture fires it): HUD banner, XP, "flag lost"
		flag.ownership_changed.emit(flag.current_owner, old)
		KegMine.bang(unit.get_parent(), flag.global_position)
		flag_taken.emit(flag)
		drop()

func _step_up() -> void:
	step += 1
	if step == Step.ARMOUR:
		unit.health_component.max_hp += ARMOUR_HP
		unit.health_component.current_hp += ARMOUR_HP
		unit.health_component.health_changed.emit(unit.health_component.current_hp, unit.health_component.max_hp)

## The keg is gone: the carrier's health goes back to its own
func drop() -> void:
	if unit and is_instance_valid(unit):
		var hc := unit.health_component
		hc.max_hp = _base_max
		hc.current_hp = minf(hc.current_hp, hc.max_hp)
	unit = null
	if get_parent():
		get_parent().remove_child(self)
	queue_free()

static func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

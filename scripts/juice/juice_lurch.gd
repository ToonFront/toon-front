class_name JuiceLurch
extends Node
# A hit jolts the victim's whole model (lane juice, rubric B4 3): a hop and a side jerk a viewer sees at 20 m, on top
# of HitFlinch's spine bend. It moves the CharacterVisual only; the rules, hit boxes and the server never read it.

const UP_M: float = 0.26
const SIDE_M: float = 0.22
const ATTACK_S: float = 0.04
const DURATION_S: float = 0.26
const FULL_DAMAGE: float = 30.0
const MIN_SHARE: float = 0.75 # the smallest hit still moves this share of the full jolt

var _visual: Node3D = null
var _unit: BaseCharacter = null
var _offset := Vector3.ZERO
var _goal := Vector3.ZERO
var _t: float = DURATION_S

static func attach(unit: BaseCharacter) -> JuiceLurch:
	var visual := unit.get("visual") as Node3D
	if visual == null:
		return null
	var lurch := JuiceLurch.new()
	lurch.name = "JuiceLurch"
	lurch._visual = visual
	lurch._unit = unit
	visual.add_child(lurch)
	unit.health_component.damage_taken.connect(lurch.kick)
	return lurch

static func envelope(t: float) -> float:
	if t < 0.0 or t >= DURATION_S:
		return 0.0
	if t < ATTACK_S:
		return t / ATTACK_S
	var u := (t - ATTACK_S) / (DURATION_S - ATTACK_S)
	return (1.0 - u) * (1.0 - u)

## The jolt for a hit of `amount` from `from`: up, and sideways (across the line of fire, so the shooter sees it)
static func jolt(amount: float, at: Vector3, from: Vector3) -> Vector3:
	var share := lerpf(MIN_SHARE, 1.0, clampf(amount / FULL_DAMAGE, 0.0, 1.0))
	var line := Vector3(at.x - from.x, 0.0, at.z - from.z)
	var side := Vector3(-line.z, 0.0, line.x).normalized() if line.length() > 0.01 else Vector3.RIGHT
	return (Vector3.UP * UP_M + side * SIDE_M) * share

func kick(amount: float, _is_headshot: bool, attacker: Node) -> void:
	if not is_instance_valid(_unit) or _unit.health_component.is_dead:
		return
	var src := attacker as Node3D
	var from := src.global_position if src and is_instance_valid(src) else _unit.global_position - _unit.global_basis.z
	var j := jolt(amount, _unit.global_position, from)
	_goal = (_visual.get_parent() as Node3D).global_basis.inverse() * j # in the frame the visual's position is in
	_t = 0.0

func active() -> bool:
	return _t < DURATION_S

func _process(delta: float) -> void:
	if _t >= DURATION_S and _offset == Vector3.ZERO:
		return
	_t += delta
	var dead: bool = _unit == null or not is_instance_valid(_unit) or _unit.health_component.is_dead
	var next := Vector3.ZERO if dead else _goal * envelope(_t)
	if not dead:
		_visual.position += next - _offset # additive: whatever else places the visual keeps its share
	_offset = next

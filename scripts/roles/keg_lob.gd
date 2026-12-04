class_name KegLob
extends Node
# Keg Mine m2 (role wave, the design owner's pick; main's ruling T-2): the Sapper lobs the keg. It lands where the crosshair
# points, at most RANGE away, on an arc (the pepper pot's landing rule: KitAbilities.landing). This node rides the keg
# while it flies and moves it; the keg's own fuse runs on (it arms 1.5 s after the throw) and nothing sets it off in
# the air (KegMine.flying). A crosshair at the feet sets it down as before (no flight under MIN_FLIGHT).
# Online the keg's place rides every snapshot (CartNet EV_KEG), so the arc needs no message of its own.
#   KegLob.throw(unit, origin, direction)   the keg, flying or set
#   KegLob.bot_dir(brain, eye)              where a bot throws: the edge of its flag's ring on the side the foes come
#                                           from (the nearest foe it knows of, else the foe camp's side)

const RANGE: float = 10.0
const MIN_FLIGHT: float = 1.0
const FLIGHT_BASE: float = 0.25
const FLIGHT_PER_M: float = 0.05
## The arc's top over the straight line, a metre thrown
const ARC_PER_M: float = 0.18
const HAND: float = 1.0
## How far round a flag a bot looks for the foe that names the side
const BOT_FOE_RANGE: float = 40.0

var from: Vector3 = Vector3.ZERO
var to: Vector3 = Vector3.ZERO
var seconds: float = 0.0
var t: float = 0.0

static func throw(unit: BaseCharacter, origin: Vector3, direction: Vector3) -> KegMine:
	var keg := KegMine.place(unit.get_parent(), KitAbilities.landing(unit, origin, direction, RANGE), unit.team, unit)
	var hand := unit.global_position + Vector3(0.0, HAND, 0.0)
	var end := keg.global_position
	var far := Vector2(end.x - hand.x, end.z - hand.z).length()
	if far < MIN_FLIGHT:
		return keg
	var lob := KegLob.new()
	lob.from = hand
	lob.to = end
	lob.seconds = FLIGHT_BASE + FLIGHT_PER_M * far
	keg.flying = true
	keg.global_position = hand
	keg.add_child(lob)
	return keg

func _physics_process(delta: float) -> void:
	var keg := get_parent() as KegMine
	t += delta
	var k := minf(t / seconds, 1.0)
	var far := Vector2(to.x - from.x, to.z - from.z).length()
	keg.global_position = from.lerp(to, k) + Vector3(0.0, 4.0 * ARC_PER_M * far * k * (1.0 - k), 0.0)
	if k >= 1.0:
		keg.flying = false
		queue_free()

## agent 9: a bot lobs only while a foe it knows of stands within GATE_M of it (a keg thrown with no foe near blew on
## nobody: foe 30-45 m away 18 % hit, 45 m and more 2 %, under 15 m 42 %). GATE_ON false is the old rule (the A/B).
const GATE_M: float = 30.0
static var gate_on: bool = true

static func bot_ready(brain: BotBrain) -> bool:
	if not gate_on:
		return true
	var unit := brain.bot_character
	return not RoleBot._known_foes(brain, KitAbilities.foes_near(unit.get_tree(), unit.team, unit.global_position, GATE_M)).is_empty()

static func bot_dir(brain: BotBrain, eye: Vector3) -> Vector3:
	var unit := brain.bot_character
	var flag := brain.target_flag
	if not is_instance_valid(flag):
		return (-unit.global_basis.z * 3.0 + Vector3(0.0, -BotBrain.EYE_HEIGHT, 0.0)).normalized()
	var centre := flag.global_position
	var side := Vector3.ZERO
	var foe := brain.current_target
	if not is_instance_valid(foe) or foe.health_component.is_dead:
		foe = null
		var best := INF
		for f in RoleBot._known_foes(brain, KitAbilities.foes_near(unit.get_tree(), unit.team, centre, BOT_FOE_RANGE)):
			var d := f.global_position.distance_to(unit.global_position)
			if d < best:
				best = d
				foe = f
	if foe != null:
		side = foe.global_position - centre
	else:
		var gm := RoleCamp.match_of(unit)
		if gm != null:
			side = gm.base_position(BaseCharacter.Team.RED if unit.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE) - centre
	side.y = 0.0
	if side.length() < 0.5:
		side = -unit.global_basis.z
		side.y = 0.0
	var at := centre + side.normalized() * CapturePoint.CAPTURE_RADIUS
	var floor_at: Variant = RoleTools.ground(unit.get_world_3d(), at, 4.0, 2.0)
	if floor_at != null:
		at = floor_at
	return (at - Vector3(0.0, 0.2, 0.0) - eye).normalized() # just under the ground there: the throw's ray ends on it

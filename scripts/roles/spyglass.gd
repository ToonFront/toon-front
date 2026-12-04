class_name Spyglass
extends RefCounted
# The Deadeye's tool (the role's id stays `lookout`), the SPYGLASS MARK (lane deadeye, the design owner's R1-R4 of 2026-12-02): a
# look along the crosshair finds every enemy in a cone, THROUGH COVER up to RANGE and in free sight up to SIGHT_RANGE
# (main's ruling D-3: the through-cover reach ADDS to the old rule), and marks it for the whole team
# (SpotBoard.mark): mates see a marked enemy through walls and on the minimap, bots of the team notice it wherever they
# look (they still need a line of sight to shoot), and it takes 1.15x damage from the team (contract 4). The passive:
# its marks last longer (RoleDef.spot_seconds, 8 s). One tap, a wide cone: no skill shot (the touch rule).

## Through cover
const RANGE: float = 40.0
## In free sight (the range of the spyglass before the mark: a Deadeye marks the foe he snipes at 60 m)
const SIGHT_RANGE: float = 75.0
## Half the cone's angle: 18 deg each side of the crosshair (about a fifth of the view's width)
const HALF_CONE_DEG: float = 18.0
## A spot made without the Lookout's passive lasts this long (a ping, M3, would use it)
const BASE_SPOT_SECONDS: float = 4.0
## Where on the body a line of sight is tried: the chest, the head (shares of the model's height)
const SIGHT_POINTS: Array[float] = [0.6, 0.92]

## Spots what the cone holds. False (no cooldown spent) when it holds no enemy to spot.
static func use(state: RoleState, origin: Vector3, direction: Vector3) -> bool:
	var found := in_view(state.unit, origin, direction)
	if found.is_empty():
		return false
	var seconds := state.role.spot_seconds if state.role.spot_seconds > 0.0 else BASE_SPOT_SECONDS
	var board := SpotBoard.of(state.get_tree())
	for enemy: BaseCharacter in found:
		board.mark(enemy, state.unit.team, seconds, state.unit)
	return true

## The living enemies inside the cone: behind cover or not up to RANGE, in sight from `origin` up to SIGHT_RANGE
static func in_view(unit: BaseCharacter, origin: Vector3, direction: Vector3) -> Array[BaseCharacter]:
	var out: Array[BaseCharacter] = []
	var cos_half := cos(deg_to_rad(HALF_CONE_DEG))
	var space := unit.get_world_3d().direct_space_state
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var other := node as BaseCharacter
		if other == null or other.team == unit.team or other.health_component.is_dead:
			continue
		for share in SIGHT_POINTS:
			var point := other.global_position + Vector3(0.0, 1.8 * share, 0.0)
			var to := point - origin
			if to.length() > SIGHT_RANGE or to.normalized().dot(direction) < cos_half:
				continue
			if to.length() <= RANGE or space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, point, 1)).is_empty():
				out.append(other)
				break
	return out

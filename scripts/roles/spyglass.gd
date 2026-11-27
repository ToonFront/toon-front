class_name Spyglass
extends RefCounted
# The Lookout's tool: a look through the spyglass along the crosshair spots every enemy in a cone that the Lookout
# can see, for the whole team (SpotBoard): mates see a spotted enemy through walls and on the minimap, and bots of the
# team notice it wherever they look (they still need a line of sight to shoot). The Lookout's passive: its spots last
# longer (RoleDef.spot_seconds). One tap, a wide cone: no skill shot (the touch rule).

const RANGE: float = 75.0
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
		board.spot(enemy, state.unit.team, seconds, state.unit)
	return true

## The living enemies inside the cone, in range and in sight from `origin`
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
			if to.length() > RANGE or to.normalized().dot(direction) < cos_half:
				continue
			if space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, point, 1)).is_empty():
				out.append(other)
				break
	return out

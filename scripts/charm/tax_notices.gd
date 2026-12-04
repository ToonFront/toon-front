class_name TaxNotices
extends Node3D
# Places one Tax Notice board (TaxBoard) at each camp: beside the spawn box (units spawn within +-3 m of the base
# point along x and +-4 m along z), 5.5-6 m from the base point, turned to face it. The first spot that has flat
# ground, a box clear of world colliders and a clear line of sight from the base point wins; the angles off the camp's
# forward are tried in a fixed order, so a map always gets the same spots. Physics queries only: no generator, no
# collider, nothing in the match changes.

## Angles (degrees off the camp's forward) and distances (m) tried, in order
const ANGLES: Array[float] = [65.0, -65.0, 80.0, -80.0, 50.0, -50.0, 95.0, -95.0, 110.0, -110.0, 35.0, -35.0, 125.0, -125.0, 140.0, -140.0]
const DISTANCES: Array[float] = [5.5, 6.0, 7.0]
## The posts stand this far either side of the board's centre (charm_kit.py)
const POST_X: float = 1.69
## Flat enough: the three feet differ by this much at most (the posts are sunk 0.3 m), and stand within this of the camp
const MAX_SPREAD: float = 0.2
const MAX_RISE: float = 1.5
## The box that must be clear of world colliders (layer 1), from 0.35 m over the feet
const CLEAR := Vector3(3.9, 3.3, 0.8)
const EYE: float = 1.6

## Boards made in this process: the Governor posts the next tax each match
static var matches_made: int = 0

var _gm: GameManager = null

static func make(gm: GameManager) -> TaxNotices:
	var node := TaxNotices.new()
	node.name = "TaxNotices"
	node._gm = gm
	return node

## The map's colliders answer queries after the first physics frames. A frame count, not an await: a coroutine left
## waiting on physics_frame in a client's match kept its stack to the end ("Pages in use exist at exit", lane greenboard)
var _settle_frames: int = 2

func _physics_process(_delta: float) -> void:
	_settle_frames -= 1
	if _settle_frames > 0:
		return
	set_physics_process(false)
	if _gm == null:
		return
	var key := TaxBoard.pick_key(MapRegistry.active().id, matches_made)
	matches_made += 1
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		var board := TaxBoard.make(key)
		add_child(board)
		board.global_transform = spot(team)

func apply_device_class() -> void:
	for board in get_children():
		if board is TaxBoard:
			(board as TaxBoard).apply_device_class()

## The board's transform at a camp (its +Z faces the base point)
func spot(team: BaseCharacter.Team) -> Transform3D:
	var base := _gm.base_position(team)
	var yaw := _gm.get_spawn_yaw(team)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var space := get_world_3d().direct_space_state
	var fallback := Transform3D()
	var have_fallback := false
	for dist in DISTANCES:
		for angle in ANGLES:
			var at := base + forward.rotated(Vector3.UP, deg_to_rad(angle)) * dist
			var basis := Basis(Vector3.UP, atan2(base.x - at.x, base.z - at.z))
			if not have_fallback:
				fallback = Transform3D(basis, Vector3(at.x, base.y, at.z))
				have_fallback = true
			var feet: Array[float] = []
			for offset in [-POST_X, 0.0, POST_X]:
				var h := _ground(space, at + basis.x * offset, base.y)
				if is_nan(h):
					break
				feet.append(h)
			if feet.size() < 3 or feet.max() - feet.min() > MAX_SPREAD or absf(feet.min() - base.y) > MAX_RISE:
				continue
			var feet_at := Vector3(at.x, feet.min(), at.z)
			if not _clear(space, Transform3D(basis, feet_at + Vector3.UP * (0.35 + CLEAR.y / 2.0))):
				continue
			var sight := PhysicsRayQueryParameters3D.create(base + Vector3.UP * EYE, feet_at + Vector3.UP * TaxBoard.BODY_Y, 1)
			if not space.intersect_ray(sight).is_empty():
				continue
			return Transform3D(basis, feet_at)
	return fallback

func _ground(space: PhysicsDirectSpaceState3D, at: Vector3, near_y: float) -> float:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(at.x, near_y + 6.0, at.z), Vector3(at.x, near_y - 6.0, at.z), ShotSkin.unit_mask()))
	return (hit.position as Vector3).y if not hit.is_empty() else NAN

func _clear(space: PhysicsDirectSpaceState3D, where: Transform3D) -> bool:
	var shape := BoxShape3D.new()
	shape.size = CLEAR
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = ShotSkin.unit_mask()
	query.transform = where
	return space.intersect_shape(query, 1).is_empty()

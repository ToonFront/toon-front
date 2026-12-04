class_name Sandbags
extends StaticBody3D
# The Sapper's tool: a wall of sandbags set down AHEAD metres in front, across the way the crosshair points; or,
# when he stands in or near a flag's ring and sees a foe, on the ring's edge facing that foe (a1, ring_edge()).
# It is Environment (layer 1): it stops rounds (WeaponBase's ray), sight (bots, the enemy cue) and bodies. a2 (role
# wave, the design owner's pick; main's ruling T-5): it is 1.6 m high, a standing body is covered whole, and it has a firing
# slit: a window through it in the middle of its width at the gun's height (SLIT_LO to SLIT_HI, SLIT_WIDE; T-6: the
# view is third-person, the camera sees over the wall, and the round's own ray from ShotLine.gun_point decides). Rounds
# and sight pass the slit both ways: that is the price of shooting out. Nobody hops it (HOPPED: a jump tops out at 1.38 m); a
# body walks round it. It stands LIFETIME seconds; one wall a Sapper.

const GROUP := &"role_sandbags"
const MODEL := "res://assets/roles/sandbags_slit.glb"
## Across, high, deep (the model's footprint)
const SIZE := Vector3(2.4, 1.6, 0.6)
## a2: the firing slit, a window through the wall: from SLIT_LO to SLIT_HI above its base, SLIT_WIDE across, in the
## middle of its width (tools/world_kit/sandbags_slit.py builds the same). T-6 a: the band is the gun's, 0.10 m under
## the lowest to 0.10 m over the highest gun point of any role, standing or crouched (ShotLine.gun_point: 1.31 m over
## the feet for both teams' models; a crouch does not lower it; tests/suites/tools_wave.gd _t6 measures it)
const SLIT_LO: float = 1.21
const SLIT_HI: float = 1.41
const SLIT_WIDE: float = 0.6
## a2: a body pressed against the wall hops over it (RoleLayer). Not this wall: it is higher than a jump.
const HOPPED: bool = false
## The wall's middle stands this far in front of the Sapper's feet
const AHEAD: float = 1.4
const LIFETIME: float = 25.0
## The ground under the wall may sit this far above or below the Sapper's feet
const STEP: float = 0.6
## a1: "near a ring" is within this of its edge; a foe is seen up to SEEN_RANGE; the wall stands on the edge, or this
## far inside it where the edge has no room; the ground there may sit RING_STEP above or below the Sapper's feet
const RING_NEAR: float = 4.0
const SEEN_RANGE: float = 45.0
const RING_TRIES: Array[float] = [0.0, 1.0, 2.0]
const RING_STEP: float = 2.0

var team: int = 0
var by: BaseCharacter = null
## A net client's copy (it collides the same, so the client's prediction meets the same wall)
var shown_only: bool = false
var age: float = 0.0
## SandbagRound: bot instance id -> [the end it walks to (-1 / +1 along the wall), seconds since it last touched]
var rounding: Dictionary = {}

## Sets the wall down. False (nothing placed) when the spot is in a wall or a body, off the ground, or behind cover
## the Sapper would have to reach through.
static func place(state: RoleState, direction: Vector3) -> bool:
	var unit := state.unit
	var spot: Variant = fit(unit, direction)
	if spot == null:
		return false
	RoleTools.replace_placed(state, GROUP)
	var wall := Sandbags.new()
	wall.name = "Sandbags"
	wall.team = unit.team
	wall.by = unit
	wall.set_meta(&"placed_by", unit)
	unit.get_parent().add_child(wall)
	wall.global_transform = spot
	return true

## Where the wall would stand for `unit` along `direction` (its base on the ground), or null when it has no room
## (feature kits: the aim marker draws this ghost; place() sets it down)
static func fit(unit: BaseCharacter, direction: Vector3) -> Variant:
	var ring := ring_edge(unit)
	if not ring.is_empty(): # a1: at the edge of the flag's ring, facing the nearest foe he sees
		for back: float in RING_TRIES:
			var spot: Variant = _fit_at(unit, (ring[0] as Vector3) + (ring[1] as Vector3) * (CapturePoint.CAPTURE_RADIUS - back), ring[1], false)
			if spot != null:
				return spot
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length() < 0.1:
		flat = -unit.global_basis.z
	flat = flat.normalized()
	return _fit_at(unit, unit.global_position + flat * AHEAD, flat, true)

## a1 (role wave, the design owner's pick): [the flag's centre, the flat bearing from it to the nearest foe `unit` sees] when the
## unit stands in or near (RING_NEAR) a flag's ring and sees a living foe (a clear line from its eye, SEEN_RANGE); else []
static func ring_edge(unit: BaseCharacter) -> Array:
	var flag: CapturePoint = null
	var near := CapturePoint.CAPTURE_RADIUS + RING_NEAR
	for node in unit.get_tree().get_nodes_in_group("capture_points"):
		var f := node as CapturePoint
		if f == null:
			continue
		var d := Vector2(f.global_position.x - unit.global_position.x, f.global_position.z - unit.global_position.z).length()
		if d <= near:
			near = d
			flag = f
	if flag == null:
		return []
	var space := unit.get_world_3d().direct_space_state
	var eye := RoleTools.eye(unit)
	var foe: BaseCharacter = null
	var best := SEEN_RANGE
	for node in unit.get_tree().get_nodes_in_group("characters"):
		var u := node as BaseCharacter
		if u == null or u.team == unit.team or u.health_component.is_dead:
			continue
		var d := u.global_position.distance_to(unit.global_position)
		if d < best and space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, u.global_position + Vector3(0.0, 1.2, 0.0), 1)).is_empty():
			best = d
			foe = u
	if foe == null:
		return []
	var side := foe.global_position - flag.global_position
	side.y = 0.0
	if side.length() < 0.5:
		return []
	return [flag.global_position, side.normalized()]

## The wall's place with its middle over `centre_xz`, its front along `flat`; null when it has no room there. `reach`:
## the Sapper sets it by hand (the ground within STEP of his feet, nothing between him and the spot)
static func _fit_at(unit: BaseCharacter, centre_xz: Vector3, flat: Vector3, reach: bool) -> Variant:
	var world := unit.get_world_3d()
	var step := STEP if reach else RING_STEP
	centre_xz.y = unit.global_position.y
	var at: Variant = RoleTools.ground(world, centre_xz, step + 0.5, step + 0.3)
	if at == null or absf((at as Vector3).y - unit.global_position.y) > step:
		return null
	var base := at as Vector3
	var space := world.direct_space_state
	var waist := Vector3(0.0, 0.6, 0.0)
	if reach and not space.intersect_ray(PhysicsRayQueryParameters3D.create(unit.global_position + waist, base + waist, ShotSkin.unit_mask())).is_empty():
		return null # a wall between the Sapper and the spot
	var basis := Basis(Vector3.UP, atan2(-flat.x, -flat.z))
	var box := BoxShape3D.new()
	box.size = SIZE
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.collision_mask = ShotSkin.unit_mask() | 2 | 4 # the map and the bodies of both teams
	query.transform = Transform3D(basis, base + Vector3(0.0, SIZE.y * 0.5 + 0.04, 0.0))
	query.exclude = [unit.get_rid()]
	if not space.intersect_shape(query, 1).is_empty():
		return null
	return Transform3D(basis, base)

## The wall's solid parts in its own space, [size, centre] each: under the slit, left and right of it, over it
static func boxes() -> Array:
	var side := (SIZE.x - SLIT_WIDE) * 0.5
	var slit_high := SLIT_HI - SLIT_LO
	return [[Vector3(SIZE.x, SLIT_LO, SIZE.z), Vector3(0.0, SLIT_LO * 0.5, 0.0)],
		[Vector3(side, slit_high, SIZE.z), Vector3(-(SLIT_WIDE + side) * 0.5, SLIT_LO + slit_high * 0.5, 0.0)],
		[Vector3(side, slit_high, SIZE.z), Vector3((SLIT_WIDE + side) * 0.5, SLIT_LO + slit_high * 0.5, 0.0)],
		[Vector3(SIZE.x, SIZE.y - SLIT_HI, SIZE.z), Vector3(0.0, (SIZE.y + SLIT_HI) * 0.5, 0.0)]]

func _ready() -> void:
	add_to_group(GROUP)
	collision_layer = 1
	collision_mask = 0
	var shape := CollisionShape3D.new() # T-11: ONE shape for the whole wall. As 4 boxes, a body on a seam touched 2 shapes of one body, and their contact order came from the broadphase, whose history a run inherits from the runs before it (det_twice: 5d00767 FAIL 2 of 2, one shape PASS 3 of 3)
	var mesh := ConcavePolygonShape3D.new()
	mesh.backface_collision = true
	var faces := PackedVector3Array()
	for part: Array in boxes():
		var h: Vector3 = (part[0] as Vector3) * 0.5
		var c: Vector3 = part[1]
		var p := func(x: float, y: float, z: float) -> Vector3: return c + Vector3(x * h.x, y * h.y, z * h.z)
		for q: Array in [[[-1,-1,-1],[1,-1,-1],[1,1,-1],[-1,1,-1]], [[-1,-1,1],[-1,1,1],[1,1,1],[1,-1,1]], [[-1,-1,-1],[-1,1,-1],[-1,1,1],[-1,-1,1]],
				[[1,-1,-1],[1,-1,1],[1,1,1],[1,1,-1]], [[-1,-1,-1],[-1,-1,1],[1,-1,1],[1,-1,-1]], [[-1,1,-1],[1,1,-1],[1,1,1],[-1,1,1]]]:
			var v: Array = []
			for k: Array in q:
				v.append(p.call(float(k[0]), float(k[1]), float(k[2])))
			faces.append_array(PackedVector3Array([v[0], v[1], v[2], v[0], v[2], v[3]]))
	mesh.set_faces(faces)
	shape.shape = mesh
	add_child(shape)
	if ResourceLoader.exists(MODEL):
		var model := (load(MODEL) as PackedScene).instantiate() as Node3D
		ToonKit.restyle(model, RoleWear.LOOK)
		add_child(model)

func _physics_process(delta: float) -> void:
	age += delta
	if age >= LIFETIME:
		get_parent().remove_child(self)
		queue_free()

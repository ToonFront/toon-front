class_name ArmsKeg
extends Node3D
# The keg mortar's lobbed keg (GAME_DESIGN 5, D20). WeaponBase.fire hands a lobbed weapon's shot to launch(). The aim's
# pitch sets the range (the arc is shown while aiming, so the player raises the aim to throw farther, as with any lob):
# PITCH_NEAR down lands at min_range, PITCH_FAR up at max_range, linear between, measured flat from the muzzle along the
# aim's yaw. So a keg reaches a point the shooter cannot see, behind cover. The keg flies a ballistic arc to the ground
# there, its flight time 1.0-1.4 s growing with the range. At the end it bursts: damage_torso at the centre down to
# blast_edge_damage at blast_radius, none past it, to enemies only, each needing a line of sight from LOS_LIFT above
# the burst (a wall between burst and body takes the blast; a wall the keg flew over does not).
# Server-authoritative: a keg on a net client (its weapon's ray answers through the NetClient) and a keg drawn from the
# server's EV_KEG (ArmsNet) only show the arc. The launch traces the arc once against the world and ends it at the
# first wall it meets, so the burst point is known at launch and sent with EV_KEG. Bots aim with aim_dir_for_range().

const GRAVITY := 30.0 ## m/s2, a toon lob: the arc drops onto a target 1.5 m behind a 1.2 m wall at 20 m
const ARC_STEPS := 16 ## segments of the launch trace
const LOS_LIFT := 0.3 ## the blast's line of sight starts this far above the burst
const WORLD_MASK := 1
const BODY_LOW := 0.0 ## a unit's body, for the blast distance: the segment from its feet to its head
const PITCH_NEAR := -20.0 ## degrees: aiming this far down (or lower) lands at min_range
const PITCH_FAR := 25.0 ## degrees: aiming this far up (or higher) lands at max_range; a level aim lands at 20 m
## Unit space, metres: how far a fully crouched body's hands carry the keg from its standing start (2026-11-25:
## the keg starts at the crouched hands, the same on client and server). Measured by the aim_pitch suite's crouch line:
## the drawn launch point rode (0.00, -0.715, 0.148) on the marine and (0.00, -0.708, 0.158) on the smuggler (+z is back:
## CrouchPose sinks the hips behind the feet). A crouched keg starts 0.71 m lower than it did on the server before.
const CROUCH_RIDE := Vector3(0.0, -0.71, 0.15)

## Suites set `manual` and advance kegs with step_all(); `live` holds every keg in flight
static var manual := false
static var live: Array = []

signal burst(at: Vector3, struck: Array)

var stats: WeaponStats
var attacker: Node
var side_team := -1 # the shooter's team at launch: its mates stay safe when the shooter is gone at the burst
var from := Vector3.ZERO
var to := Vector3.ZERO
var flight := 1.0
var t := 0.0
var cosmetic := false

## A lobbed shot along `direction` (the keg leaves the muzzle; the crosshair's origin does not matter). Returns
## WeaponBase.fire's dictionary: no hit yet, `position` the burst point, `keg` the keg in flight (null when no tree holds it)
static func launch(weapon: WeaponBase, _origin: Vector3, direction: Vector3, attacker: Node) -> Dictionary:
	var s := weapon.stats
	var muzzle := muzzle_of(weapon)
	var planned := plan(weapon, direction)
	var keg := ArmsKeg.new()
	keg.stats = s
	keg.attacker = attacker
	keg.side_team = (attacker as BaseCharacter).team if attacker is BaseCharacter else -1
	keg.from = weapon.muzzle_point.global_position if weapon.muzzle_point else muzzle # seen leaving the model worn (the rules: muzzle)
	keg.to = planned[0]
	keg.flight = planned[1]
	keg.cosmetic = weapon.ray_resolver.is_valid() and weapon.ray_resolver.get_method() == &"_client_resolve" # NetClient (no class ref: a cycle)
	var tree := weapon.get_tree()
	(tree.current_scene if tree.current_scene else tree.root).add_child(keg)
	keg.global_position = keg.from
	weapon.keg_launched.emit(keg.to, keg.flight)
	ArmsSound.shot(weapon)
	return {"hit": false, "position": keg.to, "is_headshot": false, "damage": 0.0, "target": null, "keg": keg}

## A keg that only shows its arc (a net client drawing another unit's EV_KEG)
static func show_arc(parent: Node, muzzle: Vector3, burst_at: Vector3, flight_s: float) -> ArmsKeg:
	var keg := ArmsKeg.new()
	keg.from = muzzle
	keg.to = burst_at
	keg.flight = maxf(0.05, flight_s)
	keg.cosmetic = true
	parent.add_child(keg)
	keg.global_position = muzzle
	return keg

## Where a keg leaves `weapon` for the rules (world space): the launch point of the model at rest (HeroArms.launch_local),
## carried at the unit's weapon mount, turned by the unit's yaw only, and moved with its stance (CROUCH_RIDE). It never
## reads the drawn body: the chest the gun rides, the aim pitch and the kick are drawn on a client only (the lean server
## stops the visual), so a start that followed them would put the client's arc where the server's keg does not fly.
## The arc preview, launch() and the bots all read it.
static func muzzle_of(weapon: WeaponBase) -> Vector3:
	var local := HeroArms.launch_local(weapon) # MuzzlePoint, or the kit's muzzle under a skin's own model (fair kegs)
	var above := weapon.get_parent()
	while above and not above is BaseCharacter:
		above = above.get_parent()
	var unit := above as BaseCharacter
	if unit == null or unit.weapon_holder == null or not unit.weapon_holder.is_ancestor_of(weapon):
		return weapon.to_global(local)
	var t := weapon.transform
	var up := weapon.get_parent() as Node3D
	while up != unit.weapon_holder:
		if up != unit.weapon_carry: # the carry rides the drawn chest: the rules hold the gun at its mount
			t = up.transform * t
		up = up.get_parent() as Node3D
	var at := unit.weapon_holder.transform * (t * local) + CROUCH_RIDE * Crouch.amount_of(unit)
	return unit.global_position + Basis(Vector3.UP, unit.rotation.y) * at

## The flat range an aim pitched `pitch_deg` throws to
static func range_for_pitch(s: WeaponStats, pitch_deg: float) -> float:
	return lerpf(s.min_range, s.max_range, clampf(inverse_lerp(PITCH_NEAR, PITCH_FAR, pitch_deg), 0.0, 1.0))

## The aim that throws `d` metres (flat) toward `toward`'s yaw: for bots, and for suites
static func aim_dir_for_range(s: WeaponStats, toward: Vector3, d: float) -> Vector3:
	var flat := Vector3(toward.x, 0.0, toward.z)
	flat = flat.normalized() if flat.length_squared() > 0.0001 else Vector3.FORWARD
	var pitch := deg_to_rad(lerpf(PITCH_NEAR, PITCH_FAR, clampf(inverse_lerp(s.min_range, s.max_range, d), 0.0, 1.0)))
	return flat * cos(pitch) + Vector3.UP * sin(pitch)

## [burst point, flight seconds] of a keg `weapon` lobs along `direction`: the range from the pitch, the ground there,
## the arc traced against the world. The arc preview and launch() both read it, so the shown arc is the flown one.
static func plan(weapon: WeaponBase, direction: Vector3) -> Array:
	var s := weapon.stats
	var muzzle := muzzle_of(weapon)
	var dir := direction.normalized()
	var flat := Vector2(dir.x, dir.z)
	flat = flat.normalized() if flat.length_squared() > 0.0001 else Vector2(0, -1)
	var d := range_for_pitch(s, rad_to_deg(asin(clampf(dir.y, -1.0, 1.0))))
	var space := weapon.get_world_3d().direct_space_state
	return plan_arc(space, s, muzzle, ground_under(space, Vector3(muzzle.x + flat.x * d, muzzle.y, muzzle.z + flat.y * d)))

static func ground_under(space: PhysicsDirectSpaceState3D, at: Vector3) -> Vector3:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 4.0, at + Vector3.DOWN * 60.0, WORLD_MASK))
	return at if hit.is_empty() else hit.position

## [burst point, flight seconds]: the aim clamped to the range band, then the arc traced against the world
static func plan_arc(space: PhysicsDirectSpaceState3D, s: WeaponStats, muzzle: Vector3, aim: Vector3) -> Array:
	var flat := Vector2(aim.x - muzzle.x, aim.z - muzzle.z)
	var d := flat.length()
	var target := aim
	if d < s.min_range or d > s.max_range:
		var dir := flat / d if d > 0.01 else Vector2(0, -1)
		d = clampf(d, s.min_range, s.max_range)
		target = ground_under(space, Vector3(muzzle.x + dir.x * d, aim.y, muzzle.z + dir.y * d))
	var span := maxf(0.01, s.max_range - s.min_range)
	var flight := lerpf(s.flight_s.x, s.flight_s.y, clampf((d - s.min_range) / span, 0.0, 1.0))
	var prev := muzzle
	for i in range(1, ARC_STEPS + 1):
		var tau := flight * i / ARC_STEPS
		var next := arc_point(muzzle, target, flight, tau)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(prev, next, WORLD_MASK))
		if not hit.is_empty():
			var share := prev.distance_to(hit.position) / maxf(0.001, prev.distance_to(next))
			return [hit.position + hit.normal * 0.05, flight * (i - 1 + share) / ARC_STEPS]
		prev = next
	return [target, flight]

## The arc's point `tau` seconds after launch: a straight line from `a` to `b` lifted by GRAVITY * tau * (T - tau) / 2
static func arc_point(a: Vector3, b: Vector3, flight_s: float, tau: float) -> Vector3:
	return a.lerp(b, tau / flight_s) + Vector3.UP * GRAVITY * tau * (flight_s - tau) * 0.5

## The burst's damage at `d` metres from the centre: linear from the centre damage to the edge damage, none past it
static func blast_damage(s: WeaponStats, d: float) -> float:
	return 0.0 if d > s.blast_radius else lerpf(s.damage_torso, s.blast_edge_damage, d / maxf(0.001, s.blast_radius))

## The point of `unit`'s body nearest `at`: the vertical segment from BODY_LOW to its head
static func body_point(unit: BaseCharacter, at: Vector3) -> Vector3:
	var low := unit.global_position + Vector3.UP * BODY_LOW
	var high := unit.global_position + Vector3.UP * unit.head_height
	return Geometry3D.get_closest_point_to_segment(at, low, high)

## Advance every keg in flight by `delta` (suites, with `manual` set)
static func step_all(delta: float) -> void:
	for keg: ArmsKeg in live.duplicate():
		if is_instance_valid(keg):
			keg.advance(delta)

func _enter_tree() -> void:
	live.append(self)

func _exit_tree() -> void:
	live.erase(self)

func _ready() -> void:
	var body := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.16
	mesh.bottom_radius = 0.16
	mesh.height = 0.34
	body.mesh = mesh
	body.material_override = ToonKit.flat(Color("7a4a2a")) # kit.PALETTE "wood"
	add_child(body)

func _physics_process(delta: float) -> void:
	if not manual:
		advance(delta)

func advance(delta: float) -> void:
	if t >= flight:
		return # burst already; freed at the end of the frame
	t = minf(flight, t + delta)
	global_position = arc_point(from, to, flight, t)
	rotation.x += delta * 9.0
	if t >= flight:
		_burst()

func _burst() -> void:
	var struck: Array = []
	if not cosmetic and stats and is_inside_tree():
		var space := get_world_3d().direct_space_state
		var who: Node = attacker if is_instance_valid(attacker) else null # online the shooter can leave mid-flight
		var side := who as BaseCharacter
		var team: int = side.team if side else side_team
		var eye := to + Vector3.UP * LOS_LIFT
		for node in get_tree().get_nodes_in_group("characters"):
			var unit := node as BaseCharacter
			if unit == null or unit.health_component.is_dead or unit.team == team:
				continue
			var at := body_point(unit, to)
			var dealt := blast_damage(stats, at.distance_to(to))
			if dealt <= 0.0 or not space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, at, WORLD_MASK)).is_empty():
				continue
			unit.health_component.take_damage(dealt, false, who, at)
			struck.append([unit, dealt])
		if not struck.is_empty() and who and who.has_signal("enemy_hit"):
			who.emit_signal("enemy_hit", false)
		Breakables.blast(get_tree(), to, stats.blast_radius, Breakables.MORTAR_POWER) # lane breakable: after the damage (the cover took this one)
	if is_inside_tree():
		CombatFX.for_tree(get_tree()).impact(to, Vector3.UP, WeaponBase.Surface.WORLD, true)
		VfxSheets.on_keg(get_tree(), to) # feature charm: the VFX sheets (keg blast, powder smoke, splash)
		ArmsSound.burst(get_tree(), to)
	live.erase(self)
	set_physics_process(false)
	burst.emit(to, struck)
	queue_free()

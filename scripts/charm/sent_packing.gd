class_name SentPacking
extends Node3D
# "Sent packing" (GAME_DESIGN 4.1): nobody dies. A beaten toon goes in a puff (a Marine in a puff of starch, a Smuggler
# in a burst of tea leaves) and its body leaves the field at once; its hat (a Marine's helmet, a Smuggler's bandana)
# pops off, spins, lands and stays until it is cleaned up: the oldest goes when the device class's cap is full, or a
# gull carries it off (HatGull). Reduced motion: the hat is simply on the ground where the toon stood: no flight, no
# spin, the same information.
# It reacts to the match's own signals (GameManager.unit_killed and unit_respawned fire offline, and on a client from
# the server's kill event), changes nothing in the match and draws from its own seeded generator.
# Cost: all hats of a team are one MultiMesh (one draw call); a puff is one emitter from a small pool. The numbers per
# device class keep the draw calls, transparent surfaces and particles inside the budgets of the suite charm_packing.

const GROUP := "sent_packing"
## Hats kept on the ground, per device class (DeviceClass.Kind order: desktop, chromebook, android, ios)
const HAT_CAP: Array[int] = [16, 8, 6, 6]
## Puffs that can show at once (each is one transparent surface); a KO past it restarts the oldest
const PUFF_POOL: Array[int] = [6, 3, 3, 3]
## Particles in one puff
const PUFF_AMOUNT: Array[int] = [24, 14, 10, 10]
const PUFF_SECONDS: float = 0.7
const GRAVITY: float = 9.8
## The hat leaves the head with this upward speed (m/s; it rises about 0.5 m) and this spin (rad/s)
const POP_SPEED: float = 3.2
const POP_SPIN: float = 14.0
const HEAD_HEIGHT: float = 1.7
## kit.PALETTE colours (tools/world_kit/kit.py): bone for starch; leaf_dark and wood for tea leaves; navy helmet;
## smuggler_red bandana
const STARCH := Color("e6dcc6")
const TEA_LEAF := Color("3f7a3a")
const TEA_STALK := Color("7a4a2a")
const HELMET := Color("24427a")
const BANDANA := Color("9e2f2a")

## Live hats, oldest first: {id, team, owner (instance id), pos, vel, yaw, spin, tilt, bounces, state ("fly"/"rest"),
## rest_at (this node's clock when it came to rest)}
var hats: Array[Dictionary] = []
## Hats a gull carries off (HatGull moves them; they are off the ground and outside the cap)
var carried: Array[Dictionary] = []
var hats_stolen: int = 0
var puffs_made: int = 0
var hats_made: int = 0
var hats_cleaned: int = 0
## Time the last update took (microseconds)
var last_update_us: int = 0

var _gm: GameManager = null
var _rng := RandomNumberGenerator.new()
var _hat_mm: Array[MultiMesh] = []
var _puffs: Array[GPUParticles3D] = []
var _puff_until: Array[float] = []
var _puff_kind: int = -1
var _time: float = 0.0
## Feature deaths: KOs whose puff waits for their body's fall (DeathClips): {unit, at, beat, since}
var _owed: Array[Dictionary] = []
## Feature slapstick: the kill gags (a body's flight out of the puff, its star, its sound)
var gags: KillGags = null
## A dead body that never marks its fall due (a model without clips) puffs this long after its KO anyway
const OWED_MAX_S: float = 1.0

static func make(gm: GameManager) -> SentPacking:
	var node := SentPacking.new()
	node.name = "SentPacking"
	node._gm = gm
	return node

func _ready() -> void:
	add_to_group(GROUP)
	_rng.seed = 20261123
	for team in 2:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _hat_mesh(team)
		mm.instance_count = HAT_CAP.max() + 1 # and one in a gull's feet
		mm.visible_instance_count = 0
		var holder := MultiMeshInstance3D.new()
		holder.name = "Hats%d" % team
		holder.multimesh = mm
		holder.material_override = ToonKit.flat(HELMET if team == 0 else BANDANA, 0.3)
		holder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.custom_aabb = AABB(Vector3(-200, -20, -200), Vector3(400, 80, 400)) # hats move: never culled by a stale box
		add_child(holder)
		_hat_mm.append(mm)
	gags = KillGags.make()
	add_child(gags)
	if _gm:
		_gm.unit_killed.connect(_on_unit_killed)
		_gm.unit_respawned.connect(_on_unit_respawned)
		_gm.match_ended.connect(func(_blue_won: bool) -> void: _pay_owed(true)) # feature deaths: no fall outlives the result

## The hat cap of the device class in use
func hat_cap() -> int:
	return HAT_CAP[DeviceClass.current]

func clear_hats() -> void:
	hats_cleaned += hats.size() + carried.size()
	hats.clear()
	carried.clear()
	_draw_hats()

## How long a hat has lain still (0 while it flies)
func rested_for(hat: Dictionary) -> float:
	return _time - float(hat.get("rest_at", _time))

## A gull takes the resting hat with this id off the ground: it leaves the cap's count. Empty when it is gone already.
func take_hat(id: int) -> Dictionary:
	for i in hats.size():
		if int(hats[i].id) == id:
			var hat: Dictionary = hats[i]
			hats.remove_at(i)
			hat.state = "carried"
			carried.append(hat)
			return hat
	return {}

## The gull has left the map with the hat
func drop_carried(id: int) -> void:
	for i in carried.size():
		if int(carried[i].id) == id:
			carried.remove_at(i)
			hats_stolen += 1
			break
	_draw_hats()

func redraw() -> void:
	_draw_hats()

# ---- a KO ------------------------------------------------------------------------------------------

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void:
	if victim == null or not is_instance_valid(victim):
		return
	# feature deaths: the body falls first (DeathClips); the puff and the hat come when its fall is due, PUFF_S after the beat
	_owed.append({"unit": victim, "at": victim.global_position, "since": _time,
		"beat": DeathClips.beat_for(victim.visual) if victim.visual else 0,
		# feature slapstick: what the gag needs from the beat (the killer may move, swap its gun or be gone by the puff)
		"killer": killer, "from": killer.global_position if killer and is_instance_valid(killer) else Vector3.INF,
		"frame": Engine.get_physics_frames(), "weapon": KillGags.weapon_id_of(killer), "role": KillGags.role_id_of(killer)})

## The puff, the body gone, the hat off: once a KO
func send_packing(victim: BaseCharacter) -> void:
	var at := victim.global_position
	if victim.visual:
		victim.visual.visible = false
	_puff(at + Vector3.UP * 1.0, victim.team)
	_drop_hat(victim, at)

func _on_unit_respawned(unit: BaseCharacter) -> void:
	_pay_owed(false, unit) # feature deaths: a KO still owed when its unit is back (a test's quick revive) puffs where it was
	if unit and is_instance_valid(unit) and unit.visual:
		unit.visual.visible = true

## Feature deaths: pays the owed KOs that are due (`all`: every one, the result is in; `unit`: that unit's, it is back).
## A body still down goes in its puff where it lies (the hips), its hat off its head; else the puff is where it fell.
func _pay_owed(all: bool = false, unit: BaseCharacter = null) -> void:
	var keep: Array[Dictionary] = []
	for o: Dictionary in _owed:
		var u = o.unit
		if not is_instance_valid(u):
			continue # the unit left the match: nothing to puff
		var down: bool = u.health_component.is_dead
		var due: bool = all or u == unit or (down and (u.visual == null or DeathClips.due(u.visual, int(o.beat)) or _time - float(o.since) >= OWED_MAX_S))
		if not due:
			keep.append(o)
			continue
		var hips := DeathClips.bone_world(u.visual, "Hips") if down else Vector3.INF
		var head := DeathClips.bone_world(u.visual, "Head") if down else Vector3.INF
		if down and u.visual:
			u.visual.visible = false
		var middle: Vector3 = hips + Vector3.UP * 0.3 if hips.is_finite() else o.at + Vector3.UP * 1.0
		_puff(middle, u.team)
		_drop_hat(u, o.at, head)
		gags.on_packed(u, o.killer if is_instance_valid(o.killer) else null, middle, o.from, o.frame, _gm.match_time if _gm else 0.0, o.weapon, o.role)
	_owed = keep

func _drop_hat(victim: BaseCharacter, at: Vector3, head: Vector3 = Vector3.INF) -> void:
	while hats.size() >= hat_cap():
		hats.pop_front()
		hats_cleaned += 1
	if head.is_finite(): # feature deaths: the hat comes off the fallen head
		at = Vector3(head.x, at.y, head.z)
	var ground := _ground_below(at + Vector3.UP * 0.5, at.y)
	var hat := {"id": hats_made, "team": victim.team, "owner": victim.get_instance_id(), "yaw": _rng.randf() * TAU,
		"tilt": _rng.randf_range(-0.3, 0.3), "bounces": 0, "ground": ground}
	hats_made += 1
	if AccessSettings.reduced_motion:
		hat.merge({"pos": Vector3(at.x, ground, at.z), "vel": Vector3.ZERO, "spin": 0.0, "state": "rest", "rest_at": _time})
	else:
		var side := Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(0.6, 1.4)
		hat.merge({"pos": Vector3(at.x, maxf(head.y, ground + 0.1), at.z) if head.is_finite() else at + Vector3.UP * HEAD_HEIGHT, "vel": Vector3(side.x, POP_SPEED, side.y),
			"spin": POP_SPIN * (1.0 if _rng.randf() < 0.5 else -1.0), "state": "fly"})
	hats.append(hat)
	_draw_hats()

func _ground_below(from: Vector3, fallback: float) -> float:
	if not is_inside_tree():
		return fallback
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 40.0, 1))
	return hit.position.y if not hit.is_empty() else fallback

# ---- the puff ----------------------------------------------------------------------------------------

func _puff(at: Vector3, team: int) -> void:
	var kind := DeviceClass.current
	_sync_pool()
	var slot := _puff_until.find(_puff_until.min()) if not _puffs.is_empty() else -1
	if (slot < 0 or _puff_until[slot] > _time) and _puffs.size() < PUFF_POOL[kind]:
		_puffs.append(_make_puff(PUFF_AMOUNT[kind]))
		_puff_until.append(0.0)
		slot = _puffs.size() - 1
	var p := _puffs[slot]
	var process := p.process_material as ParticleProcessMaterial
	if team == 0: # starch: a soft white cloud that hangs and rises
		process.color = STARCH
		process.color_initial_ramp = null
		process.gravity = Vector3(0.0, 0.6, 0.0)
		process.spread = 180.0
		process.initial_velocity_min = 1.0
		process.initial_velocity_max = 2.2
		process.scale_min = 0.2
		process.scale_max = 0.34
	else: # tea leaves: small dark flecks thrown up that flutter down
		process.color = Color.WHITE
		process.color_initial_ramp = _tea_ramp()
		process.gravity = Vector3(0.0, -4.0, 0.0)
		process.spread = 70.0
		process.initial_velocity_min = 2.0
		process.initial_velocity_max = 3.6
		process.scale_min = 0.06
		process.scale_max = 0.11
	VfxSheets.dress(p, &"starch_puff" if team == 0 else &"tea_leaves") # the generated sheets' rows (step 6)
	p.global_position = at
	p.restart()
	p.emitting = true
	_puff_until[slot] = _time + PUFF_SECONDS
	puffs_made += 1

## A new device class: a new pool of its size. Feature deaths: also run each tick, since the first puff after a switch now
## waits for a fall and the old class's puffs would draw (and count in frame_cost) until then.
func _sync_pool() -> void:
	if _puff_kind == DeviceClass.current:
		return
	for old in _puffs:
		old.queue_free()
	_puffs.clear()
	_puff_until.clear()
	_puff_kind = DeviceClass.current

func _make_puff(amount: int) -> GPUParticles3D:
	var p := FxKit.emitter({"amount": amount, "lifetime": PUFF_SECONDS, "one_shot": true, "explosiveness": 0.95,
		"box": Vector3(0.25, 0.6, 0.25), "additive": false})
	p.process_material = (p.process_material as ParticleProcessMaterial).duplicate() # each puff its own colour
	p.name = "Puff%d" % _puffs.size()
	add_child(p)
	return p

static var _tea: GradientTexture1D = null

static func _tea_ramp() -> GradientTexture1D:
	if _tea == null:
		var g := Gradient.new()
		g.set_color(0, TEA_LEAF)
		g.set_color(1, TEA_STALK)
		_tea = GradientTexture1D.new()
		_tea.gradient = g
	return _tea

# ---- the hats ----------------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_time += delta
	if not _puffs.is_empty():
		_sync_pool()
	if not _owed.is_empty():
		_pay_owed()
	var moving := false
	for hat in hats:
		if hat.state == "fly":
			_fly(hat, delta)
			moving = true
	if moving:
		_draw_hats()
	last_update_us = Time.get_ticks_usec() - t0

func _fly(hat: Dictionary, delta: float) -> void:
	var vel: Vector3 = hat.vel
	var pos: Vector3 = hat.pos
	vel.y -= GRAVITY * delta
	pos += vel * delta
	hat.yaw += hat.spin * delta
	if pos.y <= hat.ground and vel.y < 0.0:
		pos.y = hat.ground
		if hat.bounces < 1 and vel.y < -2.0: # one small hop, then it lies still
			vel = Vector3(vel.x * 0.4, -vel.y * 0.25, vel.z * 0.4)
			hat.spin *= 0.35
			hat.bounces += 1
		else:
			vel = Vector3.ZERO
			hat.spin = 0.0
			hat.state = "rest"
			hat.rest_at = _time
	hat.vel = vel
	hat.pos = pos

## The transform a hat is drawn with
func hat_transform(hat: Dictionary) -> Transform3D:
	var basis := Basis(Vector3.UP, hat.yaw)
	if hat.state == "fly":
		basis = basis * Basis(Vector3.RIGHT, sin(_time * 9.0 + float(hat.id)) * 0.45)
	else:
		basis = basis * Basis(Vector3.RIGHT, hat.tilt)
	return Transform3D(basis, hat.pos)

func _draw_hats() -> void:
	var counts := [0, 0]
	for hat in hats + carried:
		var team: int = hat.team
		_hat_mm[team].set_instance_transform(counts[team], hat_transform(hat))
		counts[team] += 1
	for team in 2:
		_hat_mm[team].visible_instance_count = counts[team]

## What the jokes cost this frame: draw calls, transparent surfaces, live particles, update time (the suite's budgets)
func frame_cost() -> Dictionary:
	var draw := 0
	var transparent := 0
	var particles := 0
	for mm in _hat_mm:
		draw += 1 if mm.visible_instance_count > 0 else 0
	for i in _puffs.size():
		if _puff_until[i] > _time:
			draw += 1
			transparent += 1
			particles += _puffs[i].amount
	return {"draw": draw, "transparent": transparent, "particles": particles, "update_us": last_update_us}

# One mesh a team's hat, built from primitives (one surface, one material): a Marine's helmet with its brim, a
# Smuggler's bandana with its knot and two tails
static func _hat_mesh(team: int) -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var parts: Array = []
	if team == 0:
		var dome := SphereMesh.new()
		dome.radius = 0.17
		dome.height = 0.17
		dome.is_hemisphere = true
		dome.radial_segments = 12
		dome.rings = 4
		var brim := CylinderMesh.new()
		brim.top_radius = 0.22
		brim.bottom_radius = 0.22
		brim.height = 0.03
		brim.radial_segments = 12
		parts = [[dome, Transform3D.IDENTITY], [brim, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.015, 0.0))]]
	else:
		var cap := SphereMesh.new()
		cap.radius = 0.15
		cap.height = 0.15
		cap.is_hemisphere = true
		cap.radial_segments = 12
		cap.rings = 4
		var knot := SphereMesh.new()
		knot.radius = 0.05
		knot.height = 0.1
		knot.radial_segments = 8
		knot.rings = 4
		var tail := BoxMesh.new()
		tail.size = Vector3(0.06, 0.025, 0.16)
		parts = [[cap, Transform3D(Basis.from_scale(Vector3(1.0, 0.85, 1.0)), Vector3.ZERO)],
			[knot, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.06, 0.15))],
			[tail, Transform3D(Basis(Vector3.UP, 0.35), Vector3(0.05, 0.03, 0.24))],
			[tail, Transform3D(Basis(Vector3.UP, -0.35), Vector3(-0.05, 0.03, 0.24))]]
	for part: Array in parts:
		st.append_from(part[0], 0, part[1])
	return st.commit()

class_name BigMoment
extends Node3D
# Lane moments (role wave, contract 1): the one frame of all four Q abilities. A Q is a moment both teams know is
# coming: THE CALL (a sound for each team, a banner, a ring on the ground) comes first, the effect starts `windup`
# seconds of MATCH time later, and the area stays on record until it ends, so another ability can ask covers().
#
#   BigMoment.call_out(user, id, at, radius, windup, seconds)   the call and the area record; the caller applies its
#                                                               own effect after `windup` seconds of match time
#   BigMoment.covers(tree, id, pos, team)                       true while an area of Q `id` covers `pos`, from the
#                                                               CALL to the end (the ring lies on the ground all that
#                                                               time); live() is the same from the end of the wind-up
#   BigMoment.foe_covers(tree, id, pos, team)                   the same asked by a foe: an area another team called;
#                                                               foe_live() from the end of the wind-up
#   BigMoment.open(...) -> BigMoment                            call_out that returns the record (follow, quiet)
#
# One node a call, a child of the level, in GROUP. It runs on the physics frame (match time; no wall clock, no RNG)
# offline and on the server. The sim reads only id, team, radius, windup, seconds, age and the node's position.
# The look (the ring) is built only where something draws (KitFx.draws); the banner and the sound are MomentBanner's.
# Online the server sends each CALL as RoleNet.EV_PLACE with a kind from RoleNet.KIND_MOMENT on (kinds 6-9, main's
# ruling R-8): only the kind, the position and the user ride the wire. Radius, wind-up and seconds are the constants
# of DEFS, which server and client both read. A quiet record (the barrel's fire on a flag ring) is not sent: the
# client's own copy of the barrel lights the ring it rolls into (BlazingBarrel).
#
# The three Qs of lane moments go through fire(): the call first, the effect after the wind-up (party: the members
# in the ring; pepper: the cloud bursts 0.8 s after the pot lands; barrel: it rolls 0.8 s after the call).

const GROUP := &"big_moments"
## The wire order of the Q ids (contract 5: the ids stay)
const IDS: Array[StringName] = [&"boarding_party", &"flare", &"pepper_pot", &"blazing_barrel"]
## id -> the shown name, the cue for the own crew, the counter for the other crew, the ring colour (kit.PALETTE
## entries, as KitFx.KINDS), follow: the area moves with its user; and the numbers of the call, the same on the
## server and on every client (R-8): the area's radius in metres, the wind-up and the effect's seconds.
## flare (shown BLACKOUT since ruling M-13; was the Broadside) is lane deadeye's: its row holds main's numbers of M-13
## (deadeye calls with the same). Its area is the smoke disc. `team` in covers() is the team that CALLED the Q; a
## FOE asks foe_covers(tree, &"flare", pos, its own team): true inside smoke that another team called.
const DEFS := {
	&"boarding_party": {"name": "BOARDING PARTY", "cue": "Stay in the ring", "counter": "Stopped by pepper and fire", "colour": Color("cfe6ee"), "follow": true,
		"radius": 15.0, "windup": 0.8, "seconds": 8.0},
	&"flare": {"name": "CUTLASS RUN", "cue": "Mark or pepper foes for him", "counter": "Face him. Stay together.", "colour": Color("ffd98a"), "follow": true,
		"radius": 6.0, "windup": 1.0, "seconds": 6.0}, # lane cutlass, M-28 (CutlassRun; the parked Blackout was BLACKOUT 10.0 / 2.0 / 5.0, M-13)
	&"pepper_pot": {"name": "PEPPER POT", "cue": "Foes inside cannot capture", "counter": "Leave the cloud", "colour": Color("c2603c"), "follow": false,
		"radius": 5.0, "windup": 1.3, "seconds": 8.0},
	&"blazing_barrel": {"name": "BLAZING BARREL", "cue": "A wall of fire", "counter": "Go around or over", "colour": Color("c9973a"), "follow": false,
		"radius": 2.0, "windup": 0.8, "seconds": 2.5},
}
## The wind-up of every Q of this lane after the call (the pepper pot's starts when it lands: + PepperCloud.FLIGHT)
const WINDUP: float = 0.8
## Boarding Party (the design owner's picks p1, p2 and R5 "each one is big"): members take this share of damage
const PARTY_GUARD: float = 0.7
## Blazing Barrel x2: the first flag ring the barrel rolls into burns this long; the other team cannot capture there
const RING_FIRE_SECONDS: float = 6.0
## A record lives at least this long after the call (the bots' "a mate called a Q within 3 s", MomentBot)
const HEARD_SECONDS: float = 3.0
const SOUND_DIR := "res://assets/audio/kits/"

var id: StringName = &""
var team: int = 0
var by: BaseCharacter = null
var radius: float = 0.0
var windup: float = 0.0
var seconds: float = 0.0
## Match seconds since the call
var age: float = 0.0
## The area moves with this node while it lives (Boarding Party: the Boarder)
var follow: Node3D = null
## An area record with no call (the barrel's fire on a flag ring): no banner, no sound
var quiet: bool = false
var shown_only: bool = false
## Boarding Party p1: the mates within the ring AT THE CALL (the user too); nobody joins later
var members: Array = []
## Blazing Barrel: where it rolls after the wind-up
var dir: Vector3 = Vector3.ZERO
## The effect began (the first physics frame at or past the wind-up); the tests read it
var started: bool = false
var _ring: MeshInstance3D = null

## Contract 1. The call for both teams and the area record.
static func call_out(user: BaseCharacter, id: StringName, at: Vector3, radius: float, windup: float, seconds: float) -> void:
	open(user, id, at, radius, windup, seconds)

## call_out that returns the record. `quiet`: the area only, no call.
static func open(user: BaseCharacter, id: StringName, at: Vector3, radius: float, windup: float, seconds: float, quiet: bool = false) -> BigMoment:
	if user == null or not is_instance_valid(user) or not user.is_inside_tree():
		return null
	var m := BigMoment.new()
	m.id = id
	m.team = user.team
	m.by = user
	m.radius = radius
	m.windup = maxf(0.0, windup)
	m.seconds = maxf(0.0, seconds)
	m.quiet = quiet
	m.name = "BigMoment"
	if not quiet and bool((DEFS.get(id, {}) as Dictionary).get("follow", false)):
		m.follow = user
	user.get_parent().add_child(m)
	m.global_position = at
	if not quiet:
		MomentBanner.announce(m) # after the place is set: the banner and the 3D sound read it (M-10)
	return m

## Contract 1. True while an area of Q `id` covers `pos` (flat distance), from the call to its end. team -1: any team.
static func covers(tree: SceneTree, id: StringName, pos: Vector3, team: int = -1) -> bool:
	return _over(tree, id, pos, team, false)

## covers() from the end of the wind-up only (the effect runs)
static func live(tree: SceneTree, id: StringName, pos: Vector3, team: int = -1) -> bool:
	return _over(tree, id, pos, team, true)

## The question of a FOE (M-13): true while an area of Q `id` called by a team other than `team` covers `pos`
## (lane deadeye: a unit inside the other team's Blackout smoke cannot use a tool or its Q)
static func foe_covers(tree: SceneTree, id: StringName, pos: Vector3, team: int) -> bool:
	return _over(tree, id, pos, team, false, true)

## foe_covers() from the end of the wind-up only (lane deadeye's Blackout lock, D-17: the wind-up leaves a counter)
static func foe_live(tree: SceneTree, id: StringName, pos: Vector3, team: int) -> bool:
	return _over(tree, id, pos, team, true, true)

static func _over(tree: SceneTree, id: StringName, pos: Vector3, team: int, after_windup: bool, foe := false) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(GROUP):
		var m := node as BigMoment
		if m == null or m.id != id or (team >= 0 and (m.team == team) == foe) or m.ended() or (after_windup and m.age < m.windup - 0.0005):
			continue
		var to := m.global_position - pos
		if Vector2(to.x, to.z).length() <= m.radius:
			return true
	return false

## The calls (never a quiet record) of `team` made at most `within` match seconds ago and at most `metres` from `pos`
static func heard(tree: SceneTree, team: int, pos: Vector3, within: float, metres: float) -> Array[BigMoment]:
	var out: Array[BigMoment] = []
	for node in tree.get_nodes_in_group(GROUP):
		var m := node as BigMoment
		if m == null or m.quiet or m.team != team or m.age > within:
			continue
		# near the Q's place or near its caller (a pot lands 20 m from the Cook who threw it)
		if m.global_position.distance_to(pos) <= metres or (is_instance_valid(m.by) and m.by.global_position.distance_to(pos) <= metres):
			out.append(m)
	return out

## The area is over (the node stays HEARD_SECONDS for heard())
func ended() -> bool:
	return age >= windup + seconds

func _ready() -> void:
	add_to_group(GROUP)
	process_physics_priority = -10 # before the abilities that read it in the same frame
	if not KitFx.draws():
		return
	var colour: Color = (DEFS.get(id, {}) as Dictionary).get("colour", Color.WHITE)
	_ring = KitFx._ring(colour, 1.0, 0.035 if radius < 4.0 else 0.25 / radius, Vector3(0.0, 0.12, 0.0))
	(_ring.mesh as TorusMesh).rings = 48 # a 15 m ring is a circle, not a 12-gon
	add_child(_ring)
	if quiet and id == &"blazing_barrel":
		_flames()
	_draw_ring()

## The fire on a flag ring (Blazing Barrel x2): flames around the ring, the barrel flame's look
func _flames() -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(BlazingBarrel.FIRE, 0.75)
	m.emission_enabled = true
	m.emission = BlazingBarrel.FIRE
	m.emission_energy_multiplier = 2.5
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var f := SphereMesh.new()
	f.radius = 0.4
	f.height = 1.3
	for i in 24:
		var flame := MeshInstance3D.new()
		flame.mesh = f
		flame.material_override = m
		flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flame.position = Vector3(cos(i * TAU / 24.0), 0.0, sin(i * TAU / 24.0)) * radius + Vector3(0.0, 0.6 + 0.15 * (i % 3), 0.0)
		add_child(flame)

func _physics_process(delta: float) -> void:
	age += delta
	if follow != null:
		var body := follow as BaseCharacter if is_instance_valid(follow) else null
		if not is_instance_valid(follow) or (body != null and body.health_component.is_dead):
			if id == &"blazing_barrel" and started:
				seconds = minf(seconds, age - windup) # the barrel is gone: its fire ends with it
			follow = null # a Boarder who fell: the ring stays where he fell (his body jumps to the spawn later)
		else:
			global_position = follow.global_position
	if age >= maxf(windup + seconds, 0.0 if quiet else HEARD_SECONDS):
		queue_free()
		return
	if not shown_only and not quiet and age >= windup and not ended():
		if not started:
			started = true
			_begin()
		_run()
	if _ring:
		_draw_ring()

## The effect starts (offline and on the server): the barrel rolls from the place of the call
func _begin() -> void:
	if id == &"blazing_barrel" and dir != Vector3.ZERO and is_instance_valid(by):
		follow = BlazingBarrel.roll(by, dir, global_position)

## The effect while it runs: a member inside the ring is in the party this frame (RoleState.party_left: capture
## PARTY_CAPTURE, pace PARTY_PACE, guard_damage, no pepper slow)
func _run() -> void:
	if id != &"boarding_party":
		return
	for mate in members:
		if not is_instance_valid(mate) or (mate as BaseCharacter).health_component.is_dead or not _inside((mate as BaseCharacter).global_position):
			continue
		var s := Roles.state(mate)
		if s:
			s.party_left = maxf(s.party_left, 0.25)
			KitFx.mark(mate, &"party", 0.3)

func _inside(pos: Vector3) -> bool:
	var to := global_position - pos
	return Vector2(to.x, to.z).length() <= radius

## The ring grows to its size over the wind-up (the timing a crew reads), stands while the effect runs, then goes
func _draw_ring() -> void:
	_ring.visible = not ended() and (id != &"blazing_barrel" or quiet or age < windup) # the rolling barrel is its own look
	var grow := 1.0 if windup <= 0.0 else clampf(age / windup, 0.15, 1.0)
	_ring.scale = Vector3(radius * grow, 1.0, radius * grow)

# ---- the three Qs of this lane (KitAbilities.use_moment: one line) ---------------------------------------------

## The numbers of Q `id` (DEFS)
static func num(id: StringName, key: String) -> float:
	return float((DEFS.get(id, {}) as Dictionary).get(key, 0.0))

## A call of Q `id` at `at` with the numbers of DEFS
static func start(user: BaseCharacter, id: StringName, at: Vector3) -> BigMoment:
	return open(user, id, at, num(id, "radius"), num(id, "windup"), num(id, "seconds"))

## Main's ruling A2: a staggered unit (lane tools) cannot fire a Q. Read safely until the merge.
static func staggered(unit: Node) -> bool:
	var s := Roles.state(unit)
	if s == null:
		return false
	var left = s.get(&"stagger_left") # untyped: null on a tree without lane tools (then a test's meta stands in)
	return float(left if left != null else s.get_meta(&"stagger_left", 0.0)) > 0.0

## Boarding Party, Pepper Pot, Blazing Barrel: the call now, the effect after the wind-up. False: nothing was used.
static func fire(state: RoleState, origin: Vector3, direction: Vector3) -> bool:
	var unit := state.unit
	if staggered(unit):
		return false
	var q: StringName = state.role.moment.id
	match q:
		&"boarding_party":
			var m := start(unit, q, unit.global_position)
			if m == null:
				return false
			for node in unit.get_tree().get_nodes_in_group("characters"):
				var mate := node as BaseCharacter
				if mate and mate.team == unit.team and not mate.health_component.is_dead and m._inside(mate.global_position):
					m.members.append(mate)
			return true
		&"pepper_pot":
			var at := KitAbilities.landing(unit, origin, direction, KitAbilities.PEPPER_RANGE)
			PepperCloud.throw(unit, at)
			return start(unit, q, at) != null
		&"blazing_barrel":
			var way := KitAbilities.flat(direction, unit)
			var m := start(unit, q, unit.global_position + way * 1.0)
			if m == null:
				return false
			m.dir = way
			return true
	return false

## Main's ruling R-7, the one damage hook (HealthComponent.take_damage): a member inside a live Boarding Party takes
## PARTY_GUARD of the damage
static func guard_damage(unit: Node, _attacker: Node, amount: float) -> float:
	var s := Roles.state(unit) if unit != null and is_instance_valid(unit) else null
	return amount * PARTY_GUARD if s != null and s.party_left > 0.0 else amount

## How many of a flag's occupants count on it (CapturePoint): a unit inside a FOE's burst pepper cloud neither
## captures nor contests (the design owner's picks r1 and r2, main's ruling M-3)
static func counted(occupants: Array) -> int:
	var n := 0
	for unit in occupants:
		if not peppered(unit):
			n += 1
	return n

static func peppered(unit: BaseCharacter) -> bool:
	if PepperCloud.linger > PepperCloud.LINGER_BASE: # M-22 A/B: a lingering pepper also keeps the foe off the count
		var st := Roles.state(unit)
		if st and st.pepper_left > 0.0:
			return true
	for node in unit.get_tree().get_nodes_in_group(PepperCloud.GROUP):
		var cloud := node as PepperCloud
		if cloud and cloud.team != unit.team and cloud.bursting() and cloud.covers(unit.global_position):
			return true
	return false

## Blazing Barrel x2: true while a foe's barrel fire burns on the ring at `flag_pos`: `team` cannot capture there
static func ring_burns(tree: SceneTree, flag_pos: Vector3, team: int) -> bool:
	for node in tree.get_nodes_in_group(GROUP):
		var m := node as BigMoment
		if m and m.quiet and m.id == &"blazing_barrel" and m.team != team and not m.ended() and m.global_position.distance_to(flag_pos) < 1.0:
			return true
	return false

## Blazing Barrel x2: the barrel reached a flag's ring: the ring burns (a quiet record at the flag). One a barrel.
static func light_ring(barrel: BlazingBarrel) -> BigMoment:
	for node in barrel.get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		if flag == null:
			continue
		var to := flag.global_position - barrel.global_position
		if Vector2(to.x, to.z).length() <= CapturePoint.CAPTURE_RADIUS and is_instance_valid(barrel.by):
			var m := open(barrel.by, &"blazing_barrel", flag.global_position, CapturePoint.CAPTURE_RADIUS, 0.0, RING_FIRE_SECONDS, true)
			if m:
				m.team = barrel.team
				m.shown_only = barrel.shown_only
			return m
	return null

# ---- the wire (RoleNet.EV_PLACE, kinds RoleNet.KIND_MOMENT + IDS index: R-8) ----------------------------------

## Server: the calls not yet sent, as EV_PLACE events appended to `out` (one line in RoleNet.server_events)
static func server_events(out: Array, tree: SceneTree, seats: Array, until_tick: int) -> void:
	for node in tree.get_nodes_in_group(GROUP):
		var m := node as BigMoment
		if m == null or m.quiet or RoleNet._announced.has(m) or IDS.find(m.id) < 0:
			continue
		RoleNet._event_id += 1
		RoleNet._announced[m] = RoleNet._event_id
		out.append([until_tick, {"type": RoleNet.EV_PLACE, "id": RoleNet._event_id, "kind": RoleNet.KIND_MOMENT + IDS.find(m.id),
			"unit": seats.find(m.by), "pos": m.global_position, "yaw": 0.0}])

## Client: the server's call of Q `IDS[index]`, drawn and called here (one line in RoleNet._show_kit_prop). The
## numbers are DEFS' (R-8).
static func shown(unit: BaseCharacter, index: int, pos: Vector3) -> BigMoment:
	if index < 0 or index >= IDS.size():
		return null
	var m := start(unit, IDS[index], pos)
	if m:
		m.shown_only = true
	return m

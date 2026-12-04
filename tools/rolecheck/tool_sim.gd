extends "res://tests/suites/kits_score.gd"
# Lane rolecheck, measures 2-4: what each of the 12 role tools does in a bot match. Measures only; changes no
# gameplay file. One whole match (sim_match and kits_score: their checks run, their MATCH and SCORE lines print).
#
#   godot --headless --fixed-fps 60 --path . --script tools/rolecheck/tool_sim.gd -- map=cove seed=N [off=<tool>]
#         [seat_role=lookout]
#
# off=<tool> (the A/B, test-only): that one tool is switched off for the BLUE side only (both sides hold the same
# kits, so an off switch on both would cancel). The switch lives here, not in the game: each physics frame a blue
# holder's cooldown is held full (F tool, E gadget) or its charge empty (Q moment). Tools:
#   grapnel spyglass stew_pot sandbags | shoulder_barge signal_bell field_bandage keg_mine
#   | boarding_party flare pepper_pot blazing_barrel
#
# Per use it records the time, the side, the flat distance to the nearest flag, and whether it DID something:
#   grapnel         the Boarder stands in the ring of the flag it went for within 10 s
#   spyglass/bell/flare  a foe it spotted is hit by the spotter's side within 5 s (also: by a mate, not the spotter)
#   stew_pot/field_bandage  a heal saved a life: hp minus the heal so far went to 0 or below, and the unit lived on
#                   (the window ends 10 s after the last heal)
#   sandbags        the wall stopped a round: a foe's shot whose line (eye to its target's chest) meets this wall, or
#                   (from 2026-12-01 agent 2) any foe round that ended inside the wall's box ("rounds" per use)
#   keg_mine        it blew with a live foe in its blast   shoulder_barge  it hit a foe
#   boarding_party  a flag turned to the side within 10 s with a party member in its ring
#   pepper_pot      a foe was in the cloud                 blazing_barrel  it burned a foe
# The human's view (measure 3): for each spot of a foe for blue, was that foe in the view of blue's seat (the bot in
# the player's place: its facing +-53.7 deg, the 75 deg camera at 16:9, and a clear sight line) in the 1.5 s before?
#
# Prints TOOLS {json} at the end.

const TOOL_OF_ROLE := {&"boarder": "grapnel", &"lookout": "spyglass", &"cook": "stew_pot", &"sapper": "sandbags"}
const GADGETS := ["shoulder_barge", "signal_bell", "field_bandage", "keg_mine"]
const MOMENTS := ["boarding_party", "flare", "pepper_pot", "blazing_barrel"]
const SPOT_WINDOW := 5.0
const SAVE_AFTER := 10.0
const SEE_BEFORE := 1.5
const HALF_FOV_H := 53.7

var off := ""
var uses: Array = [] ## {tool, team, t, dist, effect, ...}
var _watch_on := false
var _hp_prev := {} # unit -> hp at the end of the last physics frame
var _hits := {} # victim -> Array of [t, attacker team, attacker]
var _board_prev := {} # foe -> {team: expiry}
var _spy_this_tick := {} # spotter -> use index (spyglass used this tick)
var _bells := {} # SignalBell -> [use index, rings seen]
var _flares := {} # Flare -> [use index, lit seen]
var _clouds := {} # PepperCloud -> use index
var _barrels := {} # BlazingBarrel -> use index
var _walls := {} # Sandbags -> use index
var _barges := [] # [use index, Barge, t]
var _grapnels := [] # [use index, unit, flag, t]
var _wall_age := {} # Sandbags -> time it was seen standing (the 1 s 'cut' look)
var _pots := {} # StewPot -> use index, until its landing burst (t1) is counted into the saves
var _saves := [] # {use, unit, heal, t_use, t_last, bandage, min_cf, died}
var _parties := [] # [use index, team, members, t]
var _spots := [] # {use, foe, team, by, t}
var _seat: BaseCharacter = null
var _seen_by_seat := {} # foe -> last time in the seat's view
var _view := [] # one row a spot of a foe for blue: {src, seen, frustum, los, dist, seat_alive, seat_lookout}
var flag_secs := [0.0, 0.0, 0.0] # OwnerTeam NEUTRAL, BLUE, RED
## Measure 3, the bell where a player would put it (from 2026-12-01 agent 2): blue's virtual bells at each flag's middle
## ("flag") and 12 m from it along the navmesh path toward red's camp ("front"). Sampled each 0.5 s: is a live red unit
## within BELL_RADIUS? At the end: windows of BELL_SECONDS starting each 20 s (the cooldown), share with a foe inside.
var _vbells := [] # {kind, flag, at, times: Array[float]}
var roles_count := [{}, {}]
## 2026-12-03 (roles part0's 10 % bar): the bots' role picks the way roles.gd counts them, spawns and respawns
var picks := {}

func _pick(u: BaseCharacter) -> void:
	var st := Roles.state(u)
	if st and st.role:
		picks[String(st.role.id)] = int(picks.get(String(st.role.id), 0)) + 1

func run() -> void:
	off = str(arg("off", ""))
	print("ROLECHECK off=", off if off != "" else "none")
	KegLob.gate_on = int(arg("keg_gate", 1)) != 0 # agent 9: the keg gate's A/B (both sides, one run)
	_watch()
	await super.run()
	_finish()

func _instrument(u: BaseCharacter) -> void:
	super._instrument(u)
	var st := Roles.state(u)
	if st == null:
		return
	var team: int = u.team
	_pick(u)
	if not gm.unit_respawned.is_connected(_pick):
		gm.unit_respawned.connect(_pick)
	if st.role:
		roles_count[team][String(st.role.id)] = int(roles_count[team].get(String(st.role.id), 0)) + 1
	u.health_component.damage_taken.connect(func(_amount, _head, attacker) -> void:
		if attacker is BaseCharacter and (attacker as BaseCharacter).team != team:
			if not _hits.has(u):
				_hits[u] = []
			_hits[u].append([now(), (attacker as BaseCharacter).team, attacker]))
	u.health_component.died.connect(func(_killer) -> void:
		for s: Dictionary in _saves:
			if s.unit == u and not s.died and now() <= s.t_last + SAVE_AFTER:
				s.died = true)
	st.tool_used.connect(func(role_id: StringName) -> void: _on_tool(u, st, role_id))
	st.gadget_used.connect(func(id: StringName) -> void: _on_gadget(u, st, id))
	st.moment_used.connect(func(id: StringName) -> void: _on_moment(u, st, id))
	for w in u.weapons:
		w.shot_fired.connect(func(_b) -> void: _on_shot(u))
		w.shot_resolved.connect(func(_from: Vector3, to: Vector3, _n: Vector3, _s, _b: bool) -> void: _on_round(u, to))

func _use(tool: String, u: BaseCharacter) -> int:
	var dist := INF
	for f in flags():
		var d: Vector3 = f.global_position - u.global_position
		dist = minf(dist, Vector2(d.x, d.z).length())
	# agent 9 diagnostic: the bot's state at the use and the flat distance to the nearest live foe (the sandbag verdict)
	var brain := brain_of(u)
	var foe_d := INF
	for c in characters():
		var f := c as BaseCharacter
		if f.team != u.team and not f.health_component.is_dead:
			foe_d = minf(foe_d, Vector2(f.global_position.x - u.global_position.x, f.global_position.z - u.global_position.z).length())
	uses.append({"tool": tool, "team": u.team, "t": now(), "dist": dist, "effect": false, "n": 0, "st": int(brain.current_state) if brain else -1, "foe_d": foe_d})
	return uses.size() - 1

func _on_tool(u: BaseCharacter, _st: RoleState, role_id: StringName) -> void:
	var tool: String = TOOL_OF_ROLE.get(role_id, "?")
	var i := _use(tool, u)
	match tool:
		"grapnel":
			var brain := brain_of(u)
			_grapnels.append([i, u, brain.target_flag if brain else null, now()])
		"spyglass":
			_spy_this_tick[u] = i
		"stew_pot":
			for pot in get_nodes_in_group(StewPot.GROUP):
				if pot.get_meta(&"placed_by", null) == u and not pot.has_meta(&"rolecheck"):
					pot.set_meta(&"rolecheck", i)
					(pot as StewPot).ticked.connect(func(_gave: float) -> void: _on_pot_tick(pot as StewPot, i))
					_pots[pot] = i
		"sandbags":
			for wall in get_nodes_in_group(Sandbags.GROUP):
				if wall.get_meta(&"placed_by", null) == u and not _walls.has(wall):
					_walls[wall] = i
					_wall_age[wall] = now()

func _on_gadget(u: BaseCharacter, st: RoleState, id: StringName) -> void:
	var i := _use(String(id), u)
	match String(id):
		"shoulder_barge":
			_barges.append([i, st.barge, now()])
		"signal_bell":
			for bell in get_nodes_in_group(SignalBell.GROUP):
				if (bell as SignalBell).by == u and not _bells.has(bell):
					_bells[bell] = [i, 0]
		"field_bandage":
			var t := now()
			_saves.append({"use": i, "unit": u, "heal": minf(40.0, u.health_component.max_hp - _hp_prev.get(u, u.health_component.current_hp)), "t_use": t, "t_last": t + 3.0, "bandage": true, "min_cf": INF, "died": false})
			for c in characters():
				var m := c as BaseCharacter
				if m != u and m.team == u.team and not m.health_component.is_dead and m.bandage_ticks_remaining == BaseCharacter.BANDAGE_TICKS \
						and m.global_position.distance_to(u.global_position) <= KitAbilities.BANDAGE_MATE_RADIUS + 0.5:
					_saves.append({"use": i, "unit": m, "heal": minf(40.0, m.health_component.max_hp - _hp_prev.get(m, m.health_component.current_hp)), "t_use": t, "t_last": t + 3.0, "bandage": true, "min_cf": INF, "died": false})
					uses[i].n = 1
		"keg_mine":
			for keg in get_nodes_in_group(KitAbilities.MINE_GROUP):
				if keg.get_meta(&"placed_by", null) == u and not (keg as KegMine).spent and not keg.has_meta(&"rolecheck"):
					keg.set_meta(&"rolecheck", i)
					var mine := keg as KegMine
					mine.blown.connect(func() -> void: _on_keg_blown(mine, i))

func _on_moment(u: BaseCharacter, _st: RoleState, id: StringName) -> void:
	var i := _use(String(id), u)
	match String(id):
		"boarding_party":
			var members: Array = []
			for c in characters():
				var s := Roles.state(c)
				if s and c.team == u.team and s.party_left >= KitAbilities.PARTY_SECONDS - 0.01:
					members.append(c)
			uses[i].n = members.size()
			_parties.append([i, u.team, members, now()])
		"flare":
			for fl in get_nodes_in_group(Flare.GROUP):
				if (fl as Flare).by == u and not _flares.has(fl):
					_flares[fl] = [i, false]
		"pepper_pot":
			for cl in get_nodes_in_group(PepperCloud.GROUP):
				if (cl as PepperCloud).by == u and not _clouds.has(cl):
					_clouds[cl] = i
		"blazing_barrel":
			for b in get_nodes_in_group(BlazingBarrel.GROUP):
				if (b as BlazingBarrel).by == u and not _barrels.has(b):
					_barrels[b] = i

# A keg blew: it did something when a foe in its blast took its damage this frame (KegMine hurts them before it emits
# blown, so a foe it killed is dead by now and still counts)
func _on_keg_blown(keg: KegMine, i: int) -> void:
	var n := 0
	var t := now()
	for c in characters():
		var foe := c as BaseCharacter
		if foe.team == keg.team or foe.global_position.distance_to(keg.global_position) > KegMine.BLAST_REACH + 0.5:
			continue
		var hs: Array = _hits.get(foe, [])
		if not hs.is_empty() and absf(float(hs.back()[0]) - t) < 0.01:
			n += 1
	uses[i].n = n
	uses[i].effect = n > 0

func _on_pot_tick(pot: StewPot, i: int) -> void:
	for m: BaseCharacter in pot.mates_in_ring():
		var gave := clampf(m.health_component.current_hp - float(_hp_prev.get(m, m.health_component.current_hp)), 0.0, StewPot.HEAL_PER_SECOND * StewPot.TICK)
		if gave <= 0.0:
			continue
		var rec: Dictionary = {}
		for s: Dictionary in _saves:
			if s.use == i and s.unit == m:
				rec = s
		if rec.is_empty():
			rec = {"use": i, "unit": m, "heal": 0.0, "t_use": now(), "t_last": now(), "bandage": false, "min_cf": INF, "died": false}
			_saves.append(rec)
			uses[i].n += 1
		rec.heal += gave
		rec.t_last = now()

# agent 9, the sandbag verdict: the bar "took a round" asks the foe to keep shooting at a body the wall hides, and a bot
# does not (the wall cuts its sight). The wall DID its work when, a second after it stood, a live foe within 45 m
# has its eye-to-chest line to the owner stopped by THIS wall: the foe that would have shot him now cannot.
func _wall_cuts_a_foe(wall: Sandbags) -> int:
	var owner_unit := wall.by
	if not is_instance_valid(owner_unit) or owner_unit.health_component.is_dead:
		return 0
	var space := owner_unit.get_world_3d().direct_space_state
	for c in characters():
		var f := c as BaseCharacter
		if f.team == owner_unit.team or f.health_component.is_dead:
			continue
		if Vector2(f.global_position.x - owner_unit.global_position.x, f.global_position.z - owner_unit.global_position.z).length() > 45.0:
			continue
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			f.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0), owner_unit.global_position + Vector3(0.0, 1.1, 0.0), 1))
		if not hit.is_empty() and hit.collider == wall:
			return 1
	return 0

# t1 (agent 9): the landing burst is a heal too. Until now only the ring's ticks counted, so a mate the 30 HP burst kept
# alive was never a save: the stew's 4 % was blind to its own biggest heal.
func _count_burst(pot: StewPot, i: int) -> void:
	for m in (pot.burst as Dictionary).keys():
		var gave: float = (pot.burst as Dictionary)[m]
		if gave <= 0.0 or not is_instance_valid(m):
			continue
		_saves.append({"use": i, "unit": m, "heal": gave, "t_use": now(), "t_last": now(), "bandage": false, "min_cf": INF, "died": false})
		uses[i].n += 1

# A foe's round toward its target: does its line meet a live wall of the target's side first?
func _on_shot(shooter: BaseCharacter) -> void:
	if _walls.is_empty():
		return
	var brain := brain_of(shooter)
	if brain == null or not is_instance_valid(brain.current_target):
		return
	var target := brain.current_target
	var hit := shooter.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(
		shooter.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0), target.global_position + Vector3(0.0, 1.1, 0.0), 1))
	if hit.is_empty() or not _walls.has(hit.collider):
		return
	var wall := hit.collider as Sandbags
	if wall.team == shooter.team:
		return
	var i: int = _walls[wall]
	uses[i].effect = true
	uses[i].n += 1

# A round of any foe ended in a live wall of the other side (the wall took a bullet). Also counts rounds aimed at
# something else that the wall caught: bots seldom shoot at a body the wall hides (it blocks their sight too).
func _on_round(shooter: BaseCharacter, to: Vector3) -> void:
	for wall in _walls.keys():
		if not is_instance_valid(wall) or (wall as Sandbags).team == shooter.team:
			continue
		var local := (wall as Sandbags).to_local(to)
		if absf(local.x) <= Sandbags.SIZE.x * 0.5 + 0.1 and absf(local.z) <= Sandbags.SIZE.z * 0.5 + 0.1 and local.y >= -0.1 and local.y <= Sandbags.SIZE.y + 0.1:
			var i: int = _walls[wall]
			uses[i].effect = true
			uses[i]["rounds"] = int(uses[i].get("rounds", 0)) + 1

# ---- each physics frame ----------------------------------------------------------------------------------------

func _watch() -> void:
	while t0 == 0:
		await physics_frame
	timeout_sec = 1500.0 # sim_match's 560 s watchdog is for an idle machine; these run four at a time under load
	for c in characters():
		if c.team == BaseCharacter.Team.BLUE and c.character_name == "Pat":
			_seat = c
	if _seat and str(arg("seat_role", "")) != "":
		Roles.assign(_seat, StringName(str(arg("seat_role", ""))))
	for f in flags():
		(f as CapturePoint).ownership_changed.connect(func(n: int, o: int) -> void: _on_flip(f, n, o))
	_vbells_setup()
	_watch_on = true
	var frame := 0
	while not gm.is_game_over:
		await physics_frame
		frame += 1
		var t := now()
		_switch_off()
		for f in flags():
			flag_secs[int(f.current_owner)] += 1.0 / 60.0
		_spot_diff(t)
		_spy_this_tick.clear()
		if frame % 3 == 0:
			_seat_view(t)
		if frame % 30 == 0:
			_vbells_sample(t)
		_poll(t)
		for c in characters():
			_hp_prev[c] = c.health_component.current_hp
	_watch_on = false

func _switch_off() -> void:
	if off == "":
		return
	for c in characters():
		if c.team != BaseCharacter.Team.BLUE:
			continue
		var s := Roles.state(c)
		if s == null or s.role == null:
			continue
		if TOOL_OF_ROLE.get(s.role.id, "") == off:
			s.tool_cooldown = 999.0
		if s.role.gadget and String(s.role.gadget.id) == off:
			s.gadget_cooldown = 999.0
			# (agent 3, 2026-12-02) BotBrain's retreat gate reads the unit's own bandage timer, not the kit's: with only
			# the kit held, a hurt Cook bot entered RETREAT_BANDAGE, the bandage failed (ticks 0), it left the state the
			# next frame and entered it again, dropping its target every other frame. Hold the unit's timer too, so the
			# arm plays a Cook with no bandage (like any other role), not a Cook that cannot fight when hurt.
			if off == "field_bandage":
				c.bandage_cooldown_timer = 999.0
		if s.role.moment and String(s.role.moment.id) == off:
			s.moment_charge = 0.0

func _spot_diff(t: float) -> void:
	var board := get_first_node_in_group(SpotBoard.GROUP) as SpotBoard
	if board == null:
		return
	# the bells that rang and the flares that lit since the last frame
	var rang := {}
	for bell in _bells.keys():
		if not is_instance_valid(bell):
			_bells.erase(bell)
			continue
		if (bell as SignalBell).rings > _bells[bell][1]:
			_bells[bell][1] = (bell as SignalBell).rings
			rang[(bell as SignalBell).by] = _bells[bell][0]
			uses[_bells[bell][0]].n = (bell as SignalBell).rings
	var lit := {}
	for fl in _flares.keys():
		if not is_instance_valid(fl):
			_flares.erase(fl)
			continue
		if (fl as Flare).lit and not _flares[fl][1]:
			_flares[fl][1] = true
			lit[(fl as Flare).by] = _flares[fl][0]
			uses[_flares[fl][0]].n = (fl as Flare).spotted
	for foe in board.spots.keys():
		if not is_instance_valid(foe):
			continue
		var now_d: Dictionary = board.spots[foe]
		var was: Dictionary = _board_prev.get(foe, {})
		for team in now_d:
			if float(now_d[team]) > float(was.get(team, -1.0)) + 0.01:
				var by: Variant = board.spotted_by.get(foe, null)
				var src := "other"
				var i := -1
				if by != null and _spy_this_tick.has(by):
					src = "spyglass"
					i = _spy_this_tick[by]
				elif by != null and lit.has(by):
					src = "flare"
					i = lit[by]
				elif by != null and rang.has(by):
					src = "signal_bell"
					i = rang[by]
				_spots.append({"use": i, "foe": foe, "team": team, "by": by, "t": t, "src": src})
				if int(team) == BaseCharacter.Team.BLUE and _seat:
					var seen_t: float = _seen_by_seat.get(foe, -INF)
					var v := _in_view(_seat, foe)
					_view.append({"src": src, "seen": t - seen_t <= SEE_BEFORE, "frustum": v.frustum, "los": v.los, "dist": v.dist,
						"seat_alive": not _seat.health_component.is_dead, "seat_is_spotter": by == _seat})
		_board_prev[foe] = now_d.duplicate()

func _in_view(seat: BaseCharacter, foe: BaseCharacter) -> Dictionary:
	var eye := seat.global_position + Vector3(0.0, BotBrain.EYE_HEIGHT, 0.0)
	var chest := foe.global_position + Vector3(0.0, 1.1, 0.0)
	var to := chest - eye
	var flat := Vector3(to.x, 0.0, to.z)
	var facing := -seat.global_basis.z
	var frustum := flat.length() > 0.1 and rad_to_deg(facing.angle_to(flat.normalized())) <= HALF_FOV_H
	var los := seat.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(eye, chest, 1)).is_empty()
	return {"frustum": frustum, "los": los, "dist": to.length()}

func _seat_view(t: float) -> void:
	if _seat == null or _seat.health_component.is_dead:
		return
	for c in characters():
		var foe := c as BaseCharacter
		if foe.team == _seat.team or foe.health_component.is_dead:
			continue
		if foe.global_position.distance_to(_seat.global_position) > 120.0:
			continue
		var v := _in_view(_seat, foe)
		if v.frustum and v.los:
			_seen_by_seat[foe] = t

func _poll(t: float) -> void:
	for g in _grapnels:
		var u := g[1] as BaseCharacter
		var f := g[2] as CapturePoint
		if uses[g[0]].effect or f == null or not is_instance_valid(f) or t - float(g[3]) > 10.0 or u.health_component.is_dead:
			continue
		var d := f.global_position - u.global_position
		if Vector2(d.x, d.z).length() <= CapturePoint.CAPTURE_RADIUS:
			uses[g[0]].effect = true
	for b in _barges:
		if b[1] != null and (b[1] as KitAbilities.Barge).hit != null:
			uses[b[0]].effect = true
	for cl in _clouds.keys():
		if not is_instance_valid(cl):
			_clouds.erase(cl)
			continue
		var n := (cl as PepperCloud).touched.size()
		uses[_clouds[cl]].n = n
		uses[_clouds[cl]].effect = n > 0
	for b in _barrels.keys():
		if not is_instance_valid(b):
			_barrels.erase(b)
			continue
		var n := (b as BlazingBarrel).burned.size()
		uses[_barrels[b]].n = n
		uses[_barrels[b]].effect = n > 0
	for w in _walls.keys():
		if not is_instance_valid(w):
			_walls.erase(w)
	for wall in _wall_age.keys():
		if not is_instance_valid(wall):
			_wall_age.erase(wall)
		elif now() - float(_wall_age[wall]) >= 1.0:
			uses[_walls[wall]]["cut"] = _wall_cuts_a_foe(wall as Sandbags)
			_wall_age.erase(wall)
	for pot in _pots.keys():
		if not is_instance_valid(pot):
			_pots.erase(pot)
		elif (pot as StewPot).burst != null:
			_count_burst(pot as StewPot, _pots[pot])
			_pots.erase(pot)
	for s: Dictionary in _saves:
		var u := s.unit as BaseCharacter
		if s.died or t > float(s.t_last) + SAVE_AFTER or not is_instance_valid(u) or u.health_component.is_dead:
			continue
		var so_far: float = s.heal * clampf((t - float(s.t_use)) / 3.0, 0.0, 1.0) if s.bandage else s.heal
		s.min_cf = minf(s.min_cf, u.health_component.current_hp - so_far)

func _on_flip(f: CapturePoint, new_owner: int, old_owner: int) -> void:
	for p in _parties:
		if now() - float(p[3]) > 10.0 or uses[p[0]].effect:
			continue
		var mine := CapturePoint.OwnerTeam.BLUE if p[1] == BaseCharacter.Team.BLUE else CapturePoint.OwnerTeam.RED
		var theirs := CapturePoint.OwnerTeam.RED if mine == CapturePoint.OwnerTeam.BLUE else CapturePoint.OwnerTeam.BLUE
		if not (new_owner == mine or (old_owner == theirs and new_owner == CapturePoint.OwnerTeam.NEUTRAL)):
			continue
		for m in p[2]:
			if is_instance_valid(m) and not (m as BaseCharacter).health_component.is_dead:
				var d: Vector3 = f.global_position - (m as BaseCharacter).global_position
				if Vector2(d.x, d.z).length() <= CapturePoint.CAPTURE_RADIUS + 1.0:
					uses[p[0]].effect = true

func _vbells_setup() -> void:
	var nav_map: RID = (characters()[0] as BaseCharacter).get_world_3d().navigation_map
	var red_camp: Vector3 = MapRegistry.active().red_camp
	for f in flags():
		var c: Vector3 = f.global_position
		_vbells.append({"kind": "flag", "flag": String(f.point_id), "at": c, "times": []})
		var path := NavigationServer3D.map_get_path(nav_map, c, red_camp, true)
		var left := 12.0
		var at := c
		for i in path.size() - 1:
			var seg := path[i].distance_to(path[i + 1])
			if seg >= left:
				at = path[i].lerp(path[i + 1], left / maxf(seg, 0.0001))
				break
			left -= seg
			at = path[i + 1]
		_vbells.append({"kind": "front", "flag": String(f.point_id), "at": at, "times": []})

func _vbells_sample(t: float) -> void:
	for b: Dictionary in _vbells:
		for c in characters():
			var foe := c as BaseCharacter
			if foe.team == BaseCharacter.Team.RED and not foe.health_component.is_dead and foe.global_position.distance_to(b.at) <= KitAbilities.BELL_RADIUS:
				b.times.append(t)
				break

func _vbells_rows(t_end: float) -> Array:
	var rows: Array = []
	for b: Dictionary in _vbells:
		var windows := 0
		var hit := 0
		var first := 0.0
		var w0 := 0.0
		while w0 + KitAbilities.BELL_SECONDS <= t_end:
			windows += 1
			for x: float in b.times:
				if x >= w0 and x <= w0 + KitAbilities.BELL_SECONDS:
					hit += 1
					first += x - w0
					break
			w0 += 20.0
		rows.append([b.kind, b.flag, windows, hit, snappedf(first / maxi(1, hit), 0.1)])
	return rows

# ---- the end ---------------------------------------------------------------------------------------------------

func _finish() -> void:
	var t_end := now()
	# spots: hit within SPOT_WINDOW by the spotter's side (any unit / a mate, not the spotter)
	var spot_hit := 0
	var spot_hit_mate := 0
	for s: Dictionary in _spots:
		var hit := false
		var mate := false
		for h: Array in _hits.get(s.foe, []):
			if h[0] > s.t and h[0] <= s.t + SPOT_WINDOW and int(h[1]) == int(s.team):
				hit = true
				mate = mate or h[2] != s.by
		spot_hit += int(hit)
		spot_hit_mate += int(mate)
		if s.use >= 0:
			uses[s.use].effect = uses[s.use].effect or hit
			uses[s.use]["mate_hit"] = bool(uses[s.use].get("mate_hit", false)) or mate
			uses[s.use]["foes"] = int(uses[s.use].get("foes", 0)) + 1
	for s: Dictionary in _saves:
		if not s.died and s.min_cf <= 0.0:
			uses[s.use].effect = true
	var rows: Array = []
	for u: Dictionary in uses:
		var phase := "early" if u.t < 60.0 else ("late" if u.t > t_end - 90.0 else "mid")
		rows.append([u.tool, u.team, snappedf(u.t, 0.1), phase, snappedf(minf(u.dist, 999.0), 0.1), int(u.effect), int(u.n), int(u.get("mate_hit", false)), int(u.get("foes", 0)), int(u.get("rounds", 0)), int(u.get("cut", 0)), int(u.get("st", -1)), snappedf(minf(float(u.get("foe_d", 999.0)), 999.0), 0.1)])
	var view_rows: Array = []
	for v: Dictionary in _view:
		view_rows.append([v.src, int(v.seen), int(v.frustum), int(v.los), snappedf(v.dist, 0.1), int(v.seat_alive), int(v.seat_is_spotter)])
	print("TOOLS " + JSON.stringify({"off": off, "map": String(MapRegistry.active().id), "t_end": snappedf(t_end, 0.1),
		"flag_secs": [snappedf(flag_secs[1], 0.1), snappedf(flag_secs[2], 0.1), snappedf(flag_secs[0], 0.1)], "roles": roles_count, "picks": picks,
		"seat_role": String(Roles.of(_seat).id) if _seat and Roles.of(_seat) else "",
		"spots": _spots.size(), "spot_hit": spot_hit, "spot_hit_mate": spot_hit_mate,
		"cols": ["tool", "team", "t", "phase", "dist_flag", "effect", "n", "mate_hit", "foes", "rounds", "cut", "state", "foe_dist"], "uses": rows,
		"view_cols": ["src", "seen_1_5s", "frustum", "los", "dist", "seat_alive", "seat_is_spotter"], "view": view_rows,
		"vbell_cols": ["kind", "flag", "windows", "with_foe", "mean_first_s"], "vbells": _vbells_rows(t_end)}))

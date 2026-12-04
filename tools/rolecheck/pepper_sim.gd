extends "res://tools/rolecheck/moment_sim.gd"
# Lane moments, M-22 (2026-12-03): WHY the Pepper Pot shows no measured effect. moment_sim plus one line that
# says what a cloud does to the foes in it. Measures only: it reads state, it changes nothing in the match.
#
#   godot --headless --fixed-fps 60 --path . --script tools/rolecheck/pepper_sim.gd -- map=cove seed=N [off=<tool>] [linger=S]
# linger=S: a foe stays peppered S s after it leaves a cloud (PepperCloud.linger; base 0.25).
#
# Prints, after moment_sim's CHARGE line:
#   PEPPER {"clouds": [[t, team, flat m to the nearest flag at landing, foes in it at burst, foe-seconds in it,
#            unique foes, foes that walked out alive, foes that died in it, flag-seconds blocked]],
#           "units": {"pep": [alive s peppered, shots, hits, damage dealt, damage taken],
#                     "clear": [the same while not peppered]}  (both teams summed),
#           "flag": {"raw_s": s a foe stood peppered on a flag ring, "blocked_s": s the flag's count dropped,
#                    "turned_s": s the capture state differs from the one without the pepper rule}}
# tools/rolecheck/pepper_table.py reads the PEPPER lines of a folder.

const DT := 1.0 / 60.0
const StallWatch := preload("res://tools/rolecheck/stall_watch.gd") # agent 10: where a hung line hangs (WD lines)

# Keys are instance ids, never the objects (agent 12): Godot 4.3 hashes an Object key by its address but compares
# freed objects as equal, so two freed keys at one reused address make `for k in dict` cycle for ever (the WD STALL
# at w:flags:pc). tools/rolecheck/objkey_cycle_selftest.gd shows it.
var _pc := {} # cloud id -> {node, t, team, dist, at_burst, foe_s, foes: {unit id: true}, inside: {unit id: true}, out, died, block_s}
var _pep := [0.0, 0, 0, 0.0, 0.0] # peppered: alive s, shots, hits, dmg dealt, dmg taken
var _clr := [0.0, 0, 0, 0.0, 0.0]
var _raw_s := 0.0
var _blocked_s := 0.0
var _turned_s := 0.0

func _peppered(u: BaseCharacter) -> bool:
	var s := Roles.state(u)
	return s != null and s.pepper_left > 0.0

func _instrument(u: BaseCharacter) -> void:
	super._instrument(u)
	for w in u.weapons:
		w.shot_fired.connect(func(_b) -> void: (_pep if _peppered(u) else _clr)[1] += 1)
	u.health_component.damage_taken.connect(func(amount, _head, attacker) -> void:
		if attacker is BaseCharacter and (attacker as BaseCharacter).team != u.team:
			var row: Array = _pep if _peppered(attacker) else _clr
			row[2] += 1
			row[3] += float(amount)
		(_pep if _peppered(u) else _clr)[4] += float(amount))

func run() -> void:
	PepperCloud.linger = float(str(arg("linger", str(PepperCloud.LINGER_BASE)))) # M-22: the one change under test
	print("PEPPER_LINGER ", PepperCloud.linger)
	var wd := StallWatch.new()
	wd.start()
	_pepper_watch()
	await super.run()
	StallWatch.mark = "done"
	wd.stop()
	var clouds: Array = []
	for c: Dictionary in _pc.values():
		clouds.append([snappedf(c.t, 0.1), c.team, snappedf(c.dist, 0.1), c.at_burst, snappedf(c.foe_s, 0.01), c.foes.size(), c.out, c.died, snappedf(c.block_s, 0.01)])
	var r := func(a: Array) -> Array: return [snappedf(a[0], 0.1), a[1], a[2], snappedf(a[3], 0.1), snappedf(a[4], 0.1)]
	print("PEPPER " + JSON.stringify({"clouds": clouds, "units": {"pep": r.call(_pep), "clear": r.call(_clr)},
		"flag": {"raw_s": snappedf(_raw_s, 0.01), "blocked_s": snappedf(_blocked_s, 0.01), "turned_s": snappedf(_turned_s, 0.01)}}))

func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

# The capture state one flag frame gives: 0 none, 1 blue gains, 2 red gains, 3 contested
func _cap_state(blue: int, red: int) -> int:
	if blue > 0 and red > 0:
		return 3
	return 1 if blue > 0 else (2 if red > 0 else 0)

func _pepper_watch() -> void:
	while t0 == 0:
		await physics_frame
	while not gm.is_game_over:
		StallWatch.mark = "idle"
		await physics_frame
		StallWatch.mark = "w:units"
		var t := now()
		for c in characters():
			if c.health_component.is_dead:
				continue
			var row: Array = _pep if _peppered(c) else _clr
			row[0] += DT
		StallWatch.mark = "w:clouds"
		for node in get_nodes_in_group(PepperCloud.GROUP):
			var cl := node as PepperCloud
			if cl == null or cl.shown_only:
				continue
			var cid := cl.get_instance_id()
			if not _pc.has(cid):
				var d := INF
				for f in flags():
					d = minf(d, _flat(f.global_position, cl.land))
				_pc[cid] = {"node": cl, "t": t, "team": cl.team, "dist": d, "at_burst": -1, "foe_s": 0.0, "foes": {}, "inside": {}, "out": 0, "died": 0, "block_s": 0.0}
			var rec: Dictionary = _pc[cid]
			if not cl.bursting():
				continue
			var now_in := {}
			for c in characters():
				if c.team != cl.team and not c.health_component.is_dead and cl.covers(c.global_position):
					now_in[c.get_instance_id()] = true
			if int(rec.at_burst) < 0:
				rec.at_burst = now_in.size()
			rec.foe_s += DT * now_in.size()
			for c in now_in:
				rec.foes[c] = true
			for uid in rec.inside:
				if not now_in.has(uid):
					var c := instance_from_id(uid)
					if is_instance_valid(c) and not (c as BaseCharacter).health_component.is_dead:
						rec.out += 1
					else:
						rec.died += 1
			rec.inside = now_in
		StallWatch.mark = "w:flags"
		for f in flags():
			StallWatch.mark = "w:flags:filter"
			var cp := f as CapturePoint
			var blue_raw := cp.blue_occupants.filter(func(c) -> bool: return is_instance_valid(c) and not c.health_component.is_dead)
			var red_raw := cp.red_occupants.filter(func(c) -> bool: return is_instance_valid(c) and not c.health_component.is_dead)
			StallWatch.mark = "w:flags:count" # agent 11: finer marks inside the block the one stall named
			var nb := BigMoment.counted(blue_raw)
			var nr := BigMoment.counted(red_raw)
			StallWatch.mark = "w:flags:raw"
			if nb < blue_raw.size() or nr < red_raw.size():
				_raw_s += DT
				if _cap_state(nb, nr) != _cap_state(blue_raw.size(), red_raw.size()):
					_turned_s += DT
				if nb == 0 and blue_raw.size() > 0 or nr == 0 and red_raw.size() > 0:
					_blocked_s += DT
				StallWatch.mark = "w:flags:pc"
				for rec: Dictionary in _pc.values():
					var cl = rec.node # untyped: a typed Object var aborts on a freed cloud (agent 13)
					if is_instance_valid(cl) and (cl as PepperCloud).bursting() and _flat((cl as PepperCloud).global_position, cp.global_position) <= CapturePoint.CAPTURE_RADIUS + KitAbilities.PEPPER_RADIUS:
						rec.block_s += DT
	StallWatch.mark = "over@%d" % Engine.get_physics_frames() # agent 11: the match ended in this physics frame

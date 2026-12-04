extends "res://tools/rolecheck/tool_sim.gd"
# Lane moments: tool_sim plus the Q (big moment) numbers of one bot match. Measures only.
#
#   godot --headless --fixed-fps 60 --path . --script tools/rolecheck/moment_sim.gd -- map=cove seed=N [off=<tool>]
#
# Prints, after tool_sim's TOOLS line:
#   CHARGE {"t_end", "units": [[name, team, role at the end, first full (s of play, -1 never), [match time of each Q]]],
#           "sources": {charge points by source}, "q": [[t, team, id, flag turns to that team within 10 s]],
#           "flips": [[t, flag index, new owner]]}
#   RUNS {CutlassRun.stats: runs, lunges, kos, refunds, misses, longest, ko_hist[0..10], back_kos, ..., bot_fired: CutlassBot.fired} (both teams)
# tools/rolecheck/charge_table.py reads the CHARGE lines of a folder (the distribution of R5: Qs a player, first Q).

const TURN_WINDOW := 10.0

var _units: Array = [] # [RoleState, name, team, [t...]]
var _q: Array = [] # [t, team, id]
var _flips: Array = [] # [t, flag index, new owner]

func _instrument(u: BaseCharacter) -> void:
	super._instrument(u)
	var st := Roles.state(u)
	if st == null:
		return
	var row := [st, String(u.character_name), int(u.team), []]
	_units.append(row)
	st.moment_used.connect(func(id: StringName) -> void:
		(row[3] as Array).append(snappedf(now(), 0.1))
		_q.append([snappedf(now(), 0.1), int(u.team), String(id)]))

func run() -> void:
	_bind_flips()
	await super.run()
	var units: Array = []
	for r: Array in _units:
		var st: RoleState = r[0]
		var ok := is_instance_valid(st)
		units.append([r[1], r[2], String(st.role.id) if ok and st.role else "", snappedf(st.first_full_at, 0.1) if ok else -1.0, r[3]])
	var q: Array = []
	for u: Array in _q:
		var turns := 0
		for f: Array in _flips:
			# CapturePoint.OwnerTeam: NEUTRAL 0, BLUE 1, RED 2; a unit's team: BLUE 0, RED 1
			if f[0] >= u[0] and f[0] <= u[0] + TURN_WINDOW and int(f[2]) == int(u[1]) + 1:
				turns += 1
		q.append([u[0], u[1], u[2], turns])
	var sources := {}
	for k in KitCharge.by_source:
		sources[String(k)] = snappedf(float(KitCharge.by_source[k]), 0.1)
	print("CHARGE " + JSON.stringify({"t_end": snappedf(now(), 0.1), "units": units, "sources": sources, "q": q, "flips": _flips, "why": MomentBot.fired}))
	# (cutlass-5) the Cutlass Run prints of the A/B (spec 9): runs, lunges, KOs, the KO histogram (wipe guard: 4+ KOs a run)
	var runs: Dictionary = CutlassRun.stats.duplicate() if not CutlassRun.stats.is_empty() else {"runs": 0}
	runs["bot_fired"] = CutlassBot.fired
	print("RUNS " + JSON.stringify(runs))

func _bind_flips() -> void:
	while t0 == 0:
		await physics_frame
	var i := 0
	for f in flags():
		var idx := i
		(f as CapturePoint).ownership_changed.connect(func(n: int, _o: int) -> void: _flips.append([snappedf(now(), 0.1), idx, n]))
		i += 1

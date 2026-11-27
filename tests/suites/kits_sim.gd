extends "res://tests/suites/kits_score.gd"
# Feature kits (BRIEF steps 4-5): one whole match played by the bots (sim_match, all its own checks), plus the kits:
#   - every ability of the four roles (the four gadgets on E, the four big moments on Q) is used by a bot at least
#     once in the match (step 4: "Sims show every ability used by bots in every match");
#   - the big moment's first full charge: the median over the units of the seconds of play until it was first full
#     (RoleState.first_full_at; a unit never full counts as never) lies in 60-120 s (step 3's charge rule).
# Run with seed=1..3 scenario=bots|human, like sim_match. Prints "KITS {json}" (uses per ability, per team, the
# charge times) for the win-share and use-count tables of the report.

var kit_uses := {} ## ability id -> uses this match
var kit_team_uses := {0: 0, 1: 0}
var kit_states: Array = []

func _instrument(u: BaseCharacter) -> void:
	super._instrument(u)
	var st := Roles.state(u)
	if st == null:
		print("KITS no RoleState on ", u.name)
		return
	kit_states.append(st)
	var team: int = u.team
	st.gadget_used.connect(func(id: StringName) -> void:
		kit_uses[id] = int(kit_uses.get(id, 0)) + 1
		kit_team_uses[team] += 1)
	st.moment_used.connect(func(id: StringName) -> void:
		kit_uses[id] = int(kit_uses.get(id, 0)) + 1
		kit_team_uses[team] += 1)

func run() -> void:
	await super.run()
	var ids: Array[StringName] = []
	for def in Roles.all():
		if def.gadget:
			ids.append(def.gadget.id)
		if def.moment:
			ids.append(def.moment.id)
	var missing := ids.filter(func(id: StringName) -> bool: return int(kit_uses.get(id, 0)) == 0)
	var full: Array = []
	for st: RoleState in kit_states:
		if is_instance_valid(st):
			full.append(st.first_full_at if st.first_full_at >= 0.0 else INF)
	full.sort()
	var median: float = INF if full.is_empty() else (full[full.size() / 2] if full.size() % 2 == 1 else (full[full.size() / 2 - 1] + full[full.size() / 2]) * 0.5)
	var uses := {}
	for id in ids:
		uses[String(id)] = int(kit_uses.get(id, 0))
	var sources := {}
	for k in KitCharge.by_source:
		sources[String(k)] = snappedf(float(KitCharge.by_source[k]), 0.1)
	print("KITS " + JSON.stringify({"uses": uses, "team_uses": [kit_team_uses[0], kit_team_uses[1]], "charge_sources": sources,
		"first_full": full.map(func(v: float) -> float: return -1.0 if v == INF else snappedf(v, 0.1)), "median_full": -1.0 if median == INF else snappedf(median, 0.1)}))
	check("kits: every ability (4 gadgets, 4 big moments) is used by a bot at least once in the match (%d abilities)" % ids.size(),
		ids.size() == 8 and missing.is_empty(), "unused: %s; uses %s" % [str(missing), str(uses)])
	between("kits: the median first full charge of the big moment lies in 60-120 s of play", -1.0 if median == INF else median, 60.0, 120.0, " s")
	metric("kits_median_first_full_s", -1.0 if median == INF else median)
	metric("kits_uses_total", kit_team_uses[0] + kit_team_uses[1])

class_name Comeback
extends Node
# The comeback wagon's rule (D22; feature escort): on Conquest only, the first team to fall behind earns the wagon
# (ComebackWagon) once a match, at its camp. Wrecked or abandoned, it never returns; the team keeps its mule cart.
#
# "Behind": trailing by BEHIND_SHARE of the starting tickets or more (42 of 165), after AFTER_S of play. Why these: the
# arc's own comeback (A4) counts a winner that trailed by 10 % after 2:00; a wagon for every 10 % gap would come in most
# matches and turn the leads that flip by themselves into routs the other way. 25 % is a gap a team does not close on
# its own often (the bots' base, tests/arc_bands.json: A4 0.38 at 10 %), and 2:00 leaves the opening fights alone.
#
# A sim turns it off with the user argument `wagon=off` (tests/suites/wagon_sim.gd plays on vs off on the same seeds);
# with the argument given (on or off) the sim (tests/suites/sim_match.gd) prints sim_line() beside its MATCH line: who
# earned it and when, the kills, and the kills from a seat (the vehicle kill share). Game code does not print.

const BEHIND_SHARE: float = 0.25
const AFTER_S: float = 120.0
## The server sends the wagon's packet (WagonNet, 151) every NET_EVERY physics frames
const NET_EVERY: int = 6
## How far from the camp pad the wagon may stand (it looks for free ground beside the team's mule cart)
const SPOTS: Array[Vector3] = [Vector3(4.5, 0.0, 0.0), Vector3(-4.5, 0.0, 0.0), Vector3(4.5, 0.0, 5.0), Vector3(-4.5, 0.0, 5.0),
	Vector3(0.0, 0.0, 6.5), Vector3(9.0, 0.0, 0.0), Vector3(-9.0, 0.0, 0.0)]

var gm: GameManager = null
var enabled: bool = true
var earned_team: int = -1
var earned_at: float = -1.0
var wagon: ComebackWagon = null
var kills: int = 0
var vehicle_kills: int = 0
var wagon_kills: int = 0
var _sim: bool = false

## Conquest only: beside CartDepot.attach in main.gd
static func attach(main: Node) -> Comeback:
	var game := main.get_node_or_null("GameManager") as GameManager
	if game == null or MatchModes.active_id() != MatchModes.CONQUEST:
		return null
	var c := Comeback.new()
	c.name = "Comeback"
	c.gm = game
	main.add_child(c)
	return c

## The team behind (0 Blue, 1 Red), or -1: trailing by BEHIND_SHARE of `start` or more after AFTER_S
static func behind_team(blue: int, red: int, start: int, t: float) -> int:
	if t < AFTER_S:
		return -1
	var need := ceili(start * BEHIND_SHARE)
	if red - blue >= need:
		return 0
	if blue - red >= need:
		return 1
	return -1

func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("wagon="):
			_sim = true
			enabled = a != "wagon=off"
	if gm:
		gm.unit_killed.connect(_on_killed)

func _physics_process(_delta: float) -> void:
	if gm == null:
		return
	if gm.is_game_over:
		return
	if int(gm.net_role) == CartDepot.ROLE_SERVER and is_instance_valid(wagon) and Engine.get_physics_frames() % NET_EVERY == 0:
		WagonNet.broadcast(wagon)
	if not enabled or earned_team >= 0 or int(gm.net_role) == CartDepot.ROLE_CLIENT:
		return
	var team := behind_team(gm.blue_tickets, gm.red_tickets, gm.starting_tickets, gm.match_time)
	if team >= 0:
		_earn(team)

func _earn(team: int) -> void:
	var depot := CartDepot.of()
	if depot == null or not depot.ready_for_play:
		return
	earned_team = team
	earned_at = gm.match_time
	wagon = ComebackWagon.create(team, int(gm.net_role) != CartDepot.ROLE_SERVER) as ComebackWagon
	wagon.cart_id = 250 + team # outside the depot's 0-249 ids
	var pad := depot.camp_pad(team)
	var yaw := pad.basis.get_euler().y
	var at := pad.origin
	depot.adopt(wagon)
	depot.carts.erase(wagon)
	depot.carts.push_front(wagon) # the team's first cart: CartBot takes it
	for off in SPOTS:
		var spot := pad * off
		if wagon.fits_at(spot, yaw):
			at = spot
			break
	wagon.pad = Transform3D(pad.basis, at)
	wagon.reset_at(at, yaw)

func _on_killed(victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void:
	if killer == null or victim == null or killer.team == victim.team:
		return
	kills += 1
	if killer.get("ride") != null:
		vehicle_kills += 1
		if killer.get("ride") == wagon:
			wagon_kills += 1

## The sim's "WAGON {json}" line of the match under `main`, or "" when there is no Comeback or no wagon= argument.
## sim_match.gd prints it after the match (the game over screen has paused the tree, so the numbers stand still).
static func sim_line(main: Node) -> String:
	var c: Comeback = main.get_node_or_null("Comeback") as Comeback if main != null else null
	if c == null or not c._sim:
		return ""
	return "WAGON " + JSON.stringify({"on": c.enabled, "earned_team": c.earned_team, "earned_at": c.earned_at, "kills": c.kills,
		"vehicle_kills": c.vehicle_kills, "wagon_kills": c.wagon_kills,
		"armour_left": c.wagon.armour if is_instance_valid(c.wagon) else 0.0})

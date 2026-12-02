class_name DamageArc
extends Control
# The damage-direction arc (GAME_DESIGN 7.3, combat report 2.4 and 4.4): when the player is hurt, an arc near the
# screen edge points toward the shooter and fades over SECONDS; a heavier hit draws a thicker arc. It turns with
# the view and follows the shooter while it lasts. One arc per shooter: a new hit from the same one refreshes it.
#
# Where the shooter is: offline a hit names its attacker (HealthComponent.damage_taken). On a net client the own
# unit's health drops with no attacker (the snapshot carries hp, not who), so the source is the enemy round that
# ended on the player: the server's EV_SHOT, drawn through the shooter's weapon (WeaponBase.shot_resolved). The two
# arrive apart (the shot is drawn on the interpolated picture, the health on the own section), so each waits up to
# MATCH_WINDOW_S for the other. A tick with no point (a burn tick) draws no arc.

const SECONDS: float = 1.0
const HALF_SPAN_DEG: float = 22.0
const RADIUS_SHARE: float = 0.42 # of the smaller screen side: near the edge, clear of the crosshair
const WIDTH_MIN: float = 5.0
const WIDTH_MAX: float = 16.0
const FULL_DAMAGE: float = 36.0 # a hit this heavy (a pistol headshot) draws the thickest arc
const COLOR := Color(1.0, 0.18, 0.12)
const OUTLINE_COLOR := Color(0.0, 0.0, 0.0, 0.45)
const MAX_ARCS: int = 4
const SHOT_NEAR_M: float = 2.5 # net: a round that ended this close to the player's chest may be the one that hurt
const MATCH_WINDOW_S: float = 0.6

var _player: Player = null
var _arcs: Array[Dictionary] = [] # {source: Vector3, shooter: BaseCharacter, amount: float, left: float}
var _shots: Array[Dictionary] = [] # net: enemy rounds that ended on the player {source, shooter, age}
var _unclaimed: Array[Dictionary] = [] # net: health drops still waiting for their round {amount, age}
var _listening: Dictionary = {} # WeaponBase instance id -> true

func _init() -> void:
	name = "DamageArc"
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT) # and offsets: on a 0x0 node in the tree the bare call keeps it 0x0 (lane calmhud)
	get_tree().node_added.connect(_on_node_added)
	for node in get_tree().get_nodes_in_group("characters"):
		_listen_below(node)

## The unit whose hits this shows
func bind_player(player: Player) -> void:
	if _player and is_instance_valid(_player) and _player.health_component.damage_taken.is_connected(_on_damage):
		_player.health_component.damage_taken.disconnect(_on_damage)
	_player = player
	_arcs.clear()
	_shots.clear()
	_unclaimed.clear()
	player.health_component.damage_taken.connect(_on_damage)

## Degrees from straight ahead to `source`, seen from `at` looking along `forward` (+ = to the right, +-180 = behind)
static func bearing_deg(at: Vector3, forward: Vector3, source: Vector3) -> float:
	var f := Vector2(forward.x, forward.z)
	var d := Vector2(source.x - at.x, source.z - at.z)
	if f.length_squared() < 1e-6 or d.length_squared() < 1e-6:
		return 0.0
	return rad_to_deg(f.angle_to(d))

static func width_for(amount: float) -> float:
	return lerpf(WIDTH_MIN, WIDTH_MAX, clampf(amount / FULL_DAMAGE, 0.0, 1.0))

## The arcs on screen now: {bearing_deg, width, alpha, shooter}
func arcs() -> Array:
	var out: Array = []
	if _player == null or not is_instance_valid(_player):
		return out
	for arc in _arcs:
		out.append({"bearing_deg": bearing_deg(_player.global_position, _forward(), arc.source), "width": width_for(arc.amount),
			"alpha": _alpha(arc.left), "shooter": arc.shooter})
	return out

func show_hit(source: Vector3, amount: float, shooter: BaseCharacter = null) -> void:
	for arc in _arcs:
		if shooter != null and arc.shooter == shooter:
			arc.source = source
			arc.amount = maxf(amount, arc.amount * _alpha(arc.left))
			arc.left = SECONDS
			queue_redraw()
			return
	if _arcs.size() >= MAX_ARCS:
		_arcs.pop_front()
	_arcs.append({"source": source, "shooter": shooter, "amount": amount, "left": SECONDS})
	queue_redraw()

func _forward() -> Vector3:
	var cam := _player.camera if _player.camera else null
	return -(cam.global_transform.basis.z if cam else _player.global_transform.basis.z)

func _alpha(left: float) -> float:
	var t := clampf(left / SECONDS, 0.0, 1.0)
	return t * (2.0 - t) # ease out: strong at first, gone at SECONDS

func _on_damage(amount: float, _is_headshot: bool, attacker: Node) -> void:
	var shooter := attacker as BaseCharacter
	if shooter:
		# a hit with a point is a round; a tick without one (burn) is not a direction to turn to
		if shooter != _player and _player.health_component.last_hit_position.is_finite():
			show_hit(shooter.global_position, amount, shooter)
		return
	if attacker != null:
		return
	# no attacker: the net client's own unit. Its round may already be here, or still on its way.
	var best := -1
	for i in _shots.size():
		if best < 0 or _shots[i].age < _shots[best].age:
			best = i
	if best >= 0:
		var shot: Dictionary = _shots[best]
		_shots.remove_at(best)
		show_hit(shot.source, amount, shot.shooter)
	else:
		_unclaimed.append({"amount": amount, "age": 0.0})

func _on_node_added(node: Node) -> void:
	if node is WeaponBase:
		_listen(node as WeaponBase)

# Instance ids are never reused, so a weapon that leaves the tree and comes back (a respawn) is not wired twice
func _listen(weapon: WeaponBase) -> void:
	var id := weapon.get_instance_id()
	if _listening.has(id):
		return
	_listening[id] = true
	weapon.shot_resolved.connect(_on_shot.bind(weapon))

func _listen_below(node: Node) -> void:
	if node is WeaponBase:
		_listen(node as WeaponBase)
	for child in node.get_children():
		_listen_below(child)

func _on_shot(_from: Vector3, to: Vector3, _normal: Vector3, surface: WeaponBase.Surface, _blazing: bool, weapon: WeaponBase) -> void:
	if surface != WeaponBase.Surface.CHARACTER or _player == null or not is_instance_valid(_player):
		return
	var shooter := _wielder(weapon)
	if shooter == null or shooter == _player or shooter.team == _player.team:
		return
	if to.distance_to(_player.global_position + Vector3(0.0, _player.aim_height, 0.0)) > SHOT_NEAR_M:
		return
	if not _unclaimed.is_empty():
		show_hit(shooter.global_position, _unclaimed.pop_front().amount, shooter)
		return
	_shots.append({"source": shooter.global_position, "shooter": shooter, "age": 0.0})

static func _wielder(weapon: WeaponBase) -> BaseCharacter:
	var above: Node = weapon.get_parent()
	while above and not above is BaseCharacter:
		above = above.get_parent()
	return above as BaseCharacter

static func _age(list: Array[Dictionary], delta: float) -> void:
	for i in range(list.size() - 1, -1, -1):
		list[i].age += delta
		if list[i].age > MATCH_WINDOW_S:
			list.remove_at(i)

func _process(delta: float) -> void:
	_age(_shots, delta)
	_age(_unclaimed, delta)
	if _arcs.is_empty():
		return
	for i in range(_arcs.size() - 1, -1, -1):
		var arc: Dictionary = _arcs[i]
		arc.left -= delta
		if arc.left <= 0.0:
			_arcs.remove_at(i)
		elif arc.shooter != null and is_instance_valid(arc.shooter) and not (arc.shooter as BaseCharacter).health_component.is_dead:
			arc.source = (arc.shooter as BaseCharacter).global_position
	queue_redraw()

## Where it draws now: each arc's box
func drawn_rects() -> Array:
	var out: Array = []
	var radius := minf(size.x, size.y) * RADIUS_SHARE
	for arc in arcs():
		var box := Rect2()
		for i in 9:
			var a := deg_to_rad(float(arc.bearing_deg) - 90.0 + lerpf(-HALF_SPAN_DEG, HALF_SPAN_DEG, i / 8.0))
			var p := size * 0.5 + Vector2.from_angle(a) * radius
			box = Rect2(p, Vector2.ZERO) if i == 0 else box.expand(p)
		out.append(box.grow(float(arc.width) * 0.5 + 1.5))
	return out

func _draw() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var centre := size * 0.5
	var radius := minf(size.x, size.y) * RADIUS_SHARE
	var half := deg_to_rad(HALF_SPAN_DEG)
	for arc in arcs():
		# bearing 0 is straight up the screen, +90 the right edge (the canvas's y points down)
		var a := deg_to_rad(float(arc.bearing_deg) - 90.0)
		var alpha: float = arc.alpha
		draw_arc(centre, radius, a - half, a + half, 24, Color(OUTLINE_COLOR, OUTLINE_COLOR.a * alpha), float(arc.width) + 3.0, true)
		draw_arc(centre, radius, a - half, a + half, 24, Color(COLOR, alpha), arc.width, true)

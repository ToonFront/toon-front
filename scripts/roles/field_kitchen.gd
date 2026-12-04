class_name FieldKitchen
extends Node3D
# Lane tools t3 (role wave, the design owner's pick): the crew combo "field kitchen". A Cook's stew pot within NEAR of a wall of
# sandbags of its own team (a mate Sapper's) opens a kitchen at the pot: for SECONDS it is where its team comes back
# (GameManager.get_team_spawn_position asks takes()), before a held flag or the home camp, as long as it is safe (the
# flags' own rule, SpawnWaves.is_safe: no living enemy within 15 m) and the mode lets a side come back at the front.
# The pot heals for its own 10 s as before; the kitchen keeps the pot standing for its 20 s, with a sign over it, and
# the death screen says so ("Back at the field kitchen in N", respawn_text()). A net client builds its own copy from
# the pot and the wall it is shown (the same rule, no message): the server alone decides where a unit comes back.

const GROUP := &"role_field_kitchens"
const POT_META := &"field_kitchen"
## The pot stands within this of the wall's middle (flat metres)
const NEAR: float = 4.0
const SECONDS: float = 20.0
## A unit comes back on a ring of this radius round the pot, at the first of BEARINGS with room and ground
const RING_M: float = 1.6
const BEARINGS: int = 8
const SIGN := "FIELD KITCHEN"

## Where takes() put the unit that comes back now
static var point: Vector3 = Vector3.ZERO

var team: int = 0
var age: float = 0.0
var pot: Node3D = null
## Units that came back here (the sims read it)
var served: int = 0
var _model: Node3D = null

## A pot's half-second look: by a wall of its team it opens its kitchen (once a pot)
static func watch(new_pot: StewPot) -> void:
	if new_pot.has_meta(POT_META):
		return
	for node in new_pot.get_tree().get_nodes_in_group(Sandbags.GROUP):
		var wall := node as Sandbags
		if wall == null or wall.team != new_pot.team:
			continue
		var d := wall.global_position - new_pot.global_position
		if Vector2(d.x, d.z).length() <= NEAR and absf(d.y) <= StewPot.REACH_Y:
			var kitchen := FieldKitchen.new()
			kitchen.name = "FieldKitchen"
			kitchen.team = new_pot.team
			kitchen.pot = new_pot
			new_pot.set_meta(POT_META, kitchen)
			new_pot.get_parent().add_child(kitchen)
			kitchen.global_position = new_pot.global_position
			return

## The open kitchen `team` comes back at now (safe, the mode allows it), or null
static func open_for(tree: SceneTree, team: int, need_seconds: float = 0.0) -> FieldKitchen:
	var best: FieldKitchen = null
	for node in tree.get_nodes_in_group(GROUP):
		var k := node as FieldKitchen
		if k == null or k.team != team or k.is_queued_for_deletion() or SECONDS - k.age < need_seconds:
			continue
		if SpawnWaves.is_safe(k, team as BaseCharacter.Team) and (best == null or k.age < best.age):
			best = k
	return best

## GameManager's hook: true when `team` comes back at a field kitchen now; `point` is the spot
static func takes(game: GameManager, team: int) -> bool:
	if game.mode != null and not game.mode.spawns_on_flags():
		return false
	var k := open_for(game.get_tree(), team)
	if k == null:
		return false
	var at: Variant = k._spot()
	if at == null:
		return false
	point = at as Vector3
	k.served += 1
	return true

## The death screen's line (HUD's hook): the kitchen is named while it stands open for the player's side until he is back
static func respawn_text(text: String, player: BaseCharacter, left: float) -> String:
	if player == null or not is_finite(left) or open_for(player.get_tree(), player.team, left) == null:
		return text
	return "Down. Back at the field kitchen in %d" % maxi(0, ceili(left))

## A free spot by the pot: ground under it, no wall or body in it. The bearings turn with the units served.
func _spot() -> Variant:
	var space := get_world_3d().direct_space_state
	var shape := CapsuleShape3D.new()
	shape.radius = 0.4
	shape.height = 1.7
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = ShotSkin.unit_mask() | 2 | 4 # the walk layer on a skinned map (lane coverline), as Sandbags
	for i in BEARINGS:
		var a := TAU * float((i + served) % BEARINGS) / float(BEARINGS)
		var at: Variant = RoleTools.ground(get_world_3d(), global_position + Vector3(cos(a), 0.0, sin(a)) * RING_M, 1.5, 1.0)
		if at == null:
			continue
		query.transform = Transform3D(Basis(), (at as Vector3) + Vector3(0.0, 0.95, 0.0))
		if space.intersect_shape(query, 1).is_empty():
			return (at as Vector3) + Vector3(0.0, 0.1, 0.0)
	return null

func _ready() -> void:
	add_to_group(GROUP)
	var label := Label3D.new()
	label.name = "Sign"
	label.text = SIGN
	label.font_size = 48
	label.pixel_size = 0.006
	label.outline_size = 12
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = TeamPalette.color(team as BaseCharacter.Team).lightened(0.35)
	label.outline_modulate = Color(0.08, 0.07, 0.06)
	label.position = Vector3(0.0, 1.5, 0.0)
	add_child(label)

func _physics_process(delta: float) -> void:
	age += delta
	if _model == null and not is_instance_valid(pot) and ResourceLoader.exists(StewPot.MODEL):
		_model = (load(StewPot.MODEL) as PackedScene).instantiate() as Node3D # the pot's ring is over: the pot itself stands on
		ToonKit.restyle(_model, RoleWear.LOOK)
		add_child(_model)
	if age >= SECONDS - 0.0001:
		queue_free()

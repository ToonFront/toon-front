class_name KegMine
extends Node3D
# The keg mine: the counter on foot to the mule cart (GAME_DESIGN 10: "every ride has a counter on foot"; 5: the
# Sapper's keg mines). A powder keg set on the road. Its small API is for the Sapper's tool (feature roles) to call:
#   KegMine.place(parent, at, team, by)   a keg on the ground at `at`, not armed yet; it arms itself after ARM_SECONDS
#   keg.arm()                             armed at once
#   keg.blow()                            blows now, armed or not (a detonator)
# Armed, it blows when an enemy cart's body comes within TRIGGER_REACH of it. The blast wrecks every enemy cart within
# BLAST_REACH (it stops dead, its riders are thrown off) and hurts enemy units within BLAST_REACH; it never hurts its
# own side (GAME_DESIGN 5: "no friendly damage"). Walkers do not set it off, unless `walker_reach` > 0 (feature kits: the
# Sapper's E sets one with a walker trigger, a `life_left` and a blast that throws bodies; its cart rules hold).
# Until the Sapper exists, a pickup at each camp hands out kegs (CartDepot: USE takes one, USE places it).

signal armed_now()
signal blown()

const ARM_SECONDS: float = 1.5
## An enemy cart's body this close to the keg sets it off (its wheels roll over it)
const TRIGGER_REACH: float = 0.5
const BLAST_REACH: float = 3.0
const BLAST_DAMAGE: float = 35.0
const MODEL := "res://assets/vehicles/keg.glb"

## BaseCharacter.Team of the side that placed it
var team: int = 0
var armed: bool = false
var spent: bool = false
## Who placed it (the blast's damage is theirs), or null
var by: BaseCharacter = null
var _arm_left: float = ARM_SECONDS
## Feature kits: an enemy on foot this close sets it off (0: carts only, the cart keg)
var walker_reach: float = 0.0
## Feature kits: seconds until it is gone unspent (0: it stays)
var life_left: float = 0.0
## Feature kits: how far the blast throws a body (toon knockback; no damage of its own)
const BLAST_KNOCK: float = 4.0
## Role wave: lobbed and still in the air (scripts/roles/keg_lob.gd); nothing sets it off until it lands
var flying: bool = false
## Set by CartNet on a server: where a blast is told to the clients (this file names no net class: see CartDepot)
static var on_blow: Callable = Callable()

## A keg on the ground at `at` (snapped down onto what is under it), not armed yet
static func place(parent: Node, at: Vector3, keg_team: int, placed_by: BaseCharacter = null) -> KegMine:
	var keg := KegMine.new()
	keg.team = keg_team
	keg.by = placed_by
	keg.name = "KegMine"
	parent.add_child(keg, true)
	var space := keg.get_world_3d().direct_space_state
	var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 1.5, 0.0), at + Vector3(0.0, -3.0, 0.0), 1))
	keg.global_position = down.position if not down.is_empty() else at
	return keg

func _ready() -> void:
	add_to_group("keg_mines")
	if CartDepot.of(self) == null or CartDepot.of(self).role != CartDepot.ROLE_SERVER:
		if DisplayServer.get_name() != "headless": # the dummy renderer logs one error per freed mesh
			add_child(model())

func arm() -> void:
	if armed or spent:
		return
	armed = true
	armed_now.emit()

## Role wave, contract 3: armed at once, whatever is left of its fuse (every node of group kit_keg_mines has it; lane
## moments calls it for a keg inside a flare or bell area)
func arm_now() -> void:
	arm()

func blow() -> void:
	if spent:
		return
	spent = true
	var depot := CartDepot.of(self)
	if depot:
		for cart in depot.carts:
			if is_instance_valid(cart) and cart.team != team and not cart.wrecked and cart.overlap_depth(global_position, BLAST_REACH) > 0.0:
				cart.wreck(by)
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit and unit.team != team and not unit.health_component.is_dead and unit.global_position.distance_to(global_position) <= BLAST_REACH:
			unit.health_component.take_damage(BLAST_DAMAGE, false, by if is_instance_valid(by) else null)
			KitFx.mark(unit, &"launch", 1.2) # feature kits: the launched body tumbles, sooty, "OW!"
	Breakables.blast(get_tree(), global_position, BLAST_REACH, Breakables.MINE_POWER) # lane breakable: the keg breaks cover
	if walker_reach > 0.0:
		KitAbilities.blast_knock(get_tree(), global_position, BLAST_REACH, BLAST_KNOCK) # feature kits: the launch
	blown.emit()
	if on_blow.is_valid():
		on_blow.call(self) # a server sends the bang to its clients (CartNet sets this)
	else:
		bang(get_parent(), global_position)
	queue_free()

func _physics_process(delta: float) -> void:
	if spent:
		return
	if life_left > 0.0:
		life_left -= delta
		if life_left <= 0.0:
			spent = true
			queue_free()
			return
	if not armed:
		_arm_left -= delta
		if _arm_left <= 0.0:
			arm()
		return
	if flying:
		return
	var depot := CartDepot.of(self)
	if depot and depot.role == CartDepot.ROLE_CLIENT:
		return
	if walker_reach > 0.0:
		for node in get_tree().get_nodes_in_group("characters"):
			var unit := node as BaseCharacter
			if unit and unit.team != team and not unit.health_component.is_dead and not is_instance_valid(unit.ride) and unit.global_position.distance_to(global_position) <= walker_reach:
				blow()
				return
	if depot == null:
		return
	for cart in depot.carts:
		if is_instance_valid(cart) and cart.team != team and not cart.wrecked and cart.overlap_depth(global_position, TRIGGER_REACH) > 0.0:
			blow()
			return

## The bang where a keg blew: a flash of powder smoke that swells and fades in half a second (a look only)
static func bang(parent: Node, at: Vector3) -> void:
	if DisplayServer.get_name() == "headless": # no look headless: the dummy renderer logs one error per freed mesh
		return
	if parent == null or not parent.is_inside_tree():
		return
	var puff := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.6
	ball.height = 1.2
	puff.mesh = ball
	puff.material_override = ToonKit.flat(Color(0.95, 0.78, 0.45))
	parent.add_child(puff)
	puff.global_position = at + Vector3(0.0, 0.6, 0.0)
	var tween := puff.create_tween()
	tween.tween_property(puff, "scale", Vector3.ONE * 4.0, 0.45).set_ease(Tween.EASE_OUT)
	tween.tween_callback(puff.queue_free)

## The keg's look: the kit model, or a plain barrel where it is not built
static func model() -> Node3D:
	if ResourceLoader.exists(MODEL):
		var model := (load(MODEL) as PackedScene).instantiate() as Node3D
		ToonKit.restyle(model)
		return model
	var mesh := MeshInstance3D.new()
	var barrel := CylinderMesh.new()
	barrel.top_radius = 0.22
	barrel.bottom_radius = 0.22
	barrel.height = 0.5
	mesh.mesh = barrel
	mesh.position = Vector3(0.0, 0.25, 0.0)
	mesh.material_override = ToonKit.flat(Color(0.48, 0.29, 0.16))
	return mesh

## The stack of kegs that marks a camp's pickup (a look only: nothing collides). `lean`: a server draws nothing.
static func pickup_prop(at: Vector3, lean: bool) -> Node3D:
	var stack := Node3D.new()
	stack.name = "KegPickup"
	stack.position = at
	if lean:
		return stack
	for offset: Vector3 in [Vector3(-0.28, 0.0, 0.0), Vector3(0.28, 0.0, 0.0), Vector3(0.0, 0.5, 0.0)]:
		var keg := model()
		keg.position += offset
		stack.add_child(keg)
	return stack

class_name BlazingBarrel
extends Node3D
# Feature kits, the Sapper's big moment (Q): a burning barrel rolled from the Sapper's feet along the crosshair (flat),
# KitAbilities.BARREL_RANGE down the lane at BARREL_SPEED, following the ground; a wall stops it. Each foe it touches
# (BARREL_REACH) burns (BaseCharacter.apply_burn_debuff, the old Blazing burn) and is knocked aside, once. A net
# client's copy rolls the same path and only shows it.

const GROUP := &"kit_barrels"
const RADIUS: float = 0.4
const COLOR := Color("7a4a2a") # kit.PALETTE wood
const FIRE := Color("c99a2e") # kit.PALETTE ochre

var team: int = 0
var by: BaseCharacter = null
var shown_only: bool = false
var dir: Vector3 = Vector3.FORWARD
var rolled: float = 0.0
## Foes it set burning (the tests read it)
var burned: Array = []
## The fire it left on a flag ring (BigMoment, quiet), null: none yet; the tests read it
var ring_fire: BigMoment = null
var _lit: bool = false
var _body: Node3D = null

## `from`: where it starts (lane moments: the place of the call); default 1 m ahead of the unit
static func roll(unit: BaseCharacter, direction: Vector3, from: Vector3 = Vector3.INF) -> BlazingBarrel:
	var b := BlazingBarrel.new()
	b.team = unit.team
	b.by = unit
	b.dir = direction
	b.name = "BlazingBarrel"
	unit.get_parent().add_child(b)
	b.global_position = from if from != Vector3.INF else unit.global_position + direction * 1.0
	b.rotation.y = atan2(direction.x, direction.z)
	return b

func _ready() -> void:
	add_to_group(GROUP)
	if not KitFx.draws():
		return # a headless engine (server, sims, tests) builds no look: KitFx.draws
	_body = Node3D.new()
	_body.position.y = RADIUS
	add_child(_body)
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = RADIUS
	c.bottom_radius = RADIUS
	c.height = 0.9
	mi.mesh = c
	mi.rotation.z = PI / 2.0
	mi.material_override = ToonKit.flat(COLOR)
	_body.add_child(mi)
	var flame := MeshInstance3D.new()
	var f := SphereMesh.new()
	f.radius = 0.45
	f.height = 1.1
	flame.mesh = f
	flame.position.y = RADIUS + 0.35
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(FIRE, 0.75)
	m.emission_enabled = true
	m.emission = FIRE
	m.emission_energy_multiplier = 2.5
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flame.material_override = m
	add_child(flame)

func _physics_process(delta: float) -> void:
	var stride := KitAbilities.BARREL_SPEED * delta
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3(0.0, RADIUS, 0.0)
	if not space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * (stride + RADIUS), 1)).is_empty():
		Breakables.blast(get_tree(), global_position + dir * RADIUS, KitAbilities.BARREL_REACH, 0.0 if shown_only else Breakables.BARREL_POWER) # lane breakable
		queue_free() # a wall stops it
		return
	var next := global_position + dir * stride
	# two rays, about 2 cm apart on both world axes: a vertical ray a hair off a grid line of a HeightMapShape3D
	# (x or z on a cell seam, along the whole line) can miss the ground and hit the bedrock below. The nudge moves x
	# AND z, so one of the two is off every seam; the higher hit is the ground (kits_abilities "barrel: rolls on the
	# ground it starts on")
	var ground_y := -INF
	for nudge: Vector3 in [Vector3.ZERO, Vector3(0.013, 0.0, 0.017)]:
		var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(next + nudge + Vector3(0.0, 0.8, 0.0), next + nudge - Vector3(0.0, 3.0, 0.0), 1))
		if not down.is_empty():
			ground_y = maxf(ground_y, (down.position as Vector3).y)
	if ground_y == -INF:
		queue_free() # off an edge
		return
	global_position = Vector3(next.x, ground_y, next.z)
	rolled += stride
	if _body:
		_body.rotate_object_local(Vector3.RIGHT, stride / RADIUS)
	if ring_fire == null and not _lit: # lane moments x2: the first flag ring it rolls into burns (a client's copy shows it)
		ring_fire = BigMoment.light_ring(self)
		_lit = ring_fire != null
	if not shown_only:
		for foe in KitAbilities.foes_near(get_tree(), team, global_position, KitAbilities.BARREL_REACH):
			if burned.has(foe):
				continue
			burned.append(foe)
			foe.apply_burn_debuff(by if is_instance_valid(by) else null)
			KitFx.mark(foe, &"burn", BaseCharacter.BURN_TICKS * BaseCharacter.BURN_TICK_INTERVAL)
			var side := Vector3(-dir.z, 0.0, dir.x)
			if side.dot(foe.global_position - global_position) < 0.0:
				side = -side
			KitAbilities.knock(foe, side * KitAbilities.BARREL_KNOCK)
	if rolled >= KitAbilities.BARREL_RANGE:
		queue_free()

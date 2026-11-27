class_name StewPot
extends Node3D
# The Cook's tool: a stew pot set down at the feet. For LIFETIME seconds it heals every living mate of the Cook's
# team (the Cook too) inside RADIUS, a little each half second, in a fight or out of it: the crew holds a flag longer.
# Enemies in the ring get nothing. One pot a Cook: a new one takes the old one's place.

const GROUP := &"role_stew_pots"
const MODEL := "res://assets/roles/stew_pot.glb"
const RADIUS: float = 4.0
const LIFETIME: float = 10.0
const HEAL_PER_SECOND: float = 6.0
const TICK: float = 0.5
## A mate this far above or below the pot is not at it (a floor above, a cellar below)
const REACH_Y: float = 2.0

var team: int = 0
var by: BaseCharacter = null
## A net client's copy: drawn, no healing (the server heals; the snapshots carry the health)
var shown_only: bool = false
var age: float = 0.0
## HP this pot has given, in all (the tests and the sims read it)
var healed: float = 0.0
var _tick: float = 0.0

## Sets a pot down at the Cook's feet. False when there is no ground under them (in the air, on a slope too steep).
static func place(state: RoleState, _direction: Vector3) -> bool:
	var unit := state.unit
	var at: Variant = spot(unit)
	if at == null:
		return false
	RoleTools.replace_placed(state, GROUP)
	var pot := StewPot.new()
	pot.name = "StewPot"
	pot.team = unit.team
	pot.by = unit
	pot.set_meta(&"placed_by", unit)
	unit.get_parent().add_child(pot)
	pot.global_position = at
	return true

## Where a pot would stand for `unit` now, or null (in the air, no ground under the feet). Feature kits: the aim marker.
static func spot(unit: BaseCharacter) -> Variant:
	if not unit.is_on_floor():
		return null
	var at: Variant = RoleTools.ground(unit.get_world_3d(), unit.global_position, 1.0, 0.5)
	if at == null:
		return null
	# a step to the side, so the Cook does not stand inside the pot
	return (at as Vector3) + unit.global_basis.x.normalized() * 0.7

func _ready() -> void:
	add_to_group(GROUP)
	if ResourceLoader.exists(MODEL):
		var model := (load(MODEL) as PackedScene).instantiate() as Node3D
		ToonKit.restyle(model, RoleWear.LOOK)
		add_child(model)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = RADIUS - 0.08
	torus.outer_radius = RADIUS
	torus.rings = 48
	torus.ring_segments = 4
	ring.mesh = torus
	ring.material_override = ToonKit.flat(TeamPalette.color(team).lerp(CharacterVisual.HEAL_COLOR, 0.5), 0.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = Vector3(0.0, 0.05, 0.0)
	ring.scale = Vector3(1.0, 0.25, 1.0)
	add_child(ring)
	var steam := FxKit.emitter({"amount": 10, "lifetime": 1.2, "one_shot": false, "color": CharacterVisual.HEAL_COLOR, "direction": Vector3.UP,
		"spread": 12.0, "speed": Vector2(0.6, 1.1), "gravity": Vector3(0, 0.6, 0), "size": Vector2(0.12, 0.22), "box": Vector3(0.25, 0.05, 0.25)})
	steam.position = Vector3(0.0, 0.62, 0.0)
	steam.emitting = true
	add_child(steam)

# A heal every TICK, the last one as the pot goes (LIFETIME / TICK heals in all)
func _physics_process(delta: float) -> void:
	age += delta
	_tick += delta
	if _tick >= TICK - 0.0001 and not shown_only:
		_tick -= TICK
		for unit in mates_in_ring():
			var before := unit.health_component.current_hp
			unit.health_component.heal(HEAL_PER_SECOND * TICK)
			healed += unit.health_component.current_hp - before
			KitCharge.heal(by, unit.health_component.current_hp - before) # feature kits: heals charge the Cook's Q
			if unit.health_component.current_hp > before:
				KitFx.mark(unit, &"heal", TICK + 0.2)
	if age >= LIFETIME - 0.0001:
		queue_free()

## The living mates of the pot's team inside the ring now
func mates_in_ring() -> Array[BaseCharacter]:
	var out: Array[BaseCharacter] = []
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.team != team or unit.health_component.is_dead:
			continue
		var d := unit.global_position - global_position
		if Vector2(d.x, d.z).length() <= RADIUS and absf(d.y) <= REACH_Y:
			out.append(unit)
	return out

class_name StewPot
extends Node3D
# The Cook's tool: a stew pot set down at the feet. For LIFETIME seconds it heals every living mate of the Cook's
# team (the Cook too) inside RADIUS, a little each half second, in a fight or out of it: the crew holds a flag longer.
# Enemies in the ring get nothing. One pot a Cook: a new one takes the old one's place.
# Role wave (the design owner's picks, lane tools):
#   t1  a burst as it lands: BURST_HP at once to every living mate within BURST_RADIUS (the Cook too), then the ring
#   t2  mates in the ring take GUARD (25 %) less damage while the pot stands (HealthComponent.take_scale)
#   t3  the crew combo "field kitchen" (scripts/roles/field_kitchen.gd): by a mate Sapper's sandbags it is a respawn point

signal ticked(gave: float) ## a heal tick: what it gave in all (a net client reckons it from what it sees)

const GROUP := &"role_stew_pots"
const MODEL := "res://assets/roles/stew_pot.glb"
const RADIUS: float = 4.0
const LIFETIME: float = 10.0
const HEAL_PER_SECOND: float = 6.0
const TICK: float = 0.5
## t1: the burst on landing
const BURST_HP: float = 30.0
const BURST_RADIUS: float = 6.0
## t2: the share of each hit a mate in the ring is spared
const GUARD: float = 0.25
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
## t1: what the landing burst gave, unit -> HP (the tests and the sims read it); null until it went off
var burst: Variant = null
## t2: the mates whose hits this pot scales now
var _guarded: Array[BaseCharacter] = []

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
	HealZoneFX.open_for(self, team, RADIUS) # lane vfx: the ground disc, its pulses and its end

# A heal every TICK, the last one as the pot goes (LIFETIME / TICK heals in all)
func _physics_process(delta: float) -> void:
	if burst == null:
		_burst()
	_guard(mates_in_ring())
	age += delta
	_tick += delta
	if _tick >= TICK - 0.0001:
		_tick -= TICK
		var gave := 0.0
		for unit in mates_in_ring():
			if shown_only: # the server heals: here only the picture of it
				gave += minf(HEAL_PER_SECOND * TICK, unit.health_component.max_hp - unit.health_component.current_hp)
				continue
			var before := unit.health_component.current_hp
			unit.health_component.heal(HEAL_PER_SECOND * TICK)
			healed += unit.health_component.current_hp - before
			gave += unit.health_component.current_hp - before
			KitCharge.heal(by, unit.health_component.current_hp - before) # feature kits: heals charge the Cook's Q
			if unit.health_component.current_hp > before:
				KitFx.mark(unit, &"heal", TICK + 0.2)
		ticked.emit(gave)
		FieldKitchen.watch(self) # t3: by a mate Sapper's sandbags the pot opens a field kitchen
	if age >= LIFETIME - 0.0001:
		queue_free()

## t1: the landing burst (the pot's first physics frame: it is in its place then). On a net client only the picture.
func _burst() -> void:
	burst = {}
	for unit in mates_in_ring(BURST_RADIUS):
		var before := unit.health_component.current_hp
		if shown_only:
			if before < unit.health_component.max_hp:
				KitFx.mark(unit, &"heal", 0.8)
			continue
		unit.health_component.heal(BURST_HP)
		var gave := unit.health_component.current_hp - before
		(burst as Dictionary)[unit] = gave
		healed += gave
		KitCharge.heal(by, gave)
		if gave > 0.0:
			KitFx.mark(unit, &"heal", 0.8)

## t2: the mates in the ring take GUARD less of every hit; a mate that left it (and stands in no other pot of its team)
## takes hits whole again. The server reckons damage: a client's copy scales nothing.
func _guard(inside: Array[BaseCharacter]) -> void:
	if shown_only:
		return
	for unit in _guarded:
		if is_instance_valid(unit) and not unit in inside and not _in_other_pot(unit):
			unit.health_component.take_scale = 1.0
	_guarded = inside
	for unit in inside:
		unit.health_component.take_scale = 1.0 - GUARD

func _in_other_pot(unit: BaseCharacter) -> bool:
	for node in get_tree().get_nodes_in_group(GROUP):
		var pot := node as StewPot
		if pot != self and pot != null and not pot.is_queued_for_deletion() and pot.team == team and not pot.shown_only and unit in pot.mates_in_ring():
			return true
	return false

func _exit_tree() -> void:
	if is_inside_tree():
		_guard([] as Array[BaseCharacter])

## The living mates of the pot's team inside the ring now (or within `radius` of the pot)
func mates_in_ring(radius: float = RADIUS) -> Array[BaseCharacter]:
	var out: Array[BaseCharacter] = []
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as BaseCharacter
		if unit == null or unit.team != team or unit.health_component.is_dead:
			continue
		var d := unit.global_position - global_position
		if Vector2(d.x, d.z).length() <= radius and absf(d.y) <= REACH_Y:
			out.append(unit)
	return out

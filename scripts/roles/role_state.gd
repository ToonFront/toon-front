class_name RoleState
extends Node
# A unit's crew role, as a child node of the unit ("RoleState"): the role it holds, the one it picked for its next
# life, the tool's cooldown and a grapnel pull in flight. Roles.assign makes it; RoleLayer gives every unit of a
# match one. It runs after the unit's own movement in a physics frame (process_physics_priority), so a pull has the
# last word on where the body is.

signal role_changed(role: RoleDef)
## The tool was used (the HUD, the sims and the tests listen)
signal tool_used(role_id: StringName)
## Feature kits: button 2 (E), the gadget, and button 3 (Q), the big moment, were used (offline and on the server, like
## tool_used). The id is the ability's (KitAbility.id: &"shoulder_barge", &"pepper_pot", ...). Deeds and clips listen.
signal gadget_used(id: StringName)
signal moment_used(id: StringName)

const NODE_NAME := "RoleState"

var unit: BaseCharacter = null
var role: RoleDef = null
## The role picked for the next life (the deploy row, or the bot picker); null: keep this one
var next_role: RoleDef = null
var tool_cooldown: float = 0.0
## How often the tool was used, this match
var tool_uses: int = 0
## A grapnel pull in flight (Grapnel.Pull), or null
var pull: Grapnel.Pull = null
## A bot picks its role again at every respawn (RolePicker); the player picks on the deploy row
var auto_pick: bool = false
## A bot's next look at its tool (RoleBot), on the unit's own physics clock
var bot_think: float = 0.0
## A bot's next look at its gadget and big moment (RoleBot._kit), on the same clock
var kit_think: float = 0.0
## Seconds until the next role change in the camp (RoleCamp)
var respec_wait: float = 0.0
## Server: this seat's role changed in the camp, tell every client now (RoleNet.server_events)
var announce: bool = false

# ---- feature kits: the gadget (E) and the big moment (Q) ----
var gadget_cooldown: float = 0.0
var gadget_uses: int = 0
## The big moment's charge, 0 .. role.moment.charge (KitCharge adds to it from play; it stays across lives)
var moment_charge: float = 0.0
var moment_uses: int = 0
## Seconds of play until the moment was first full this match (-1: not yet; the sims read it)
var first_full_at: float = -1.0
var alive_clock: float = 0.0
## A Shoulder Barge in flight (KitAbilities.Barge), or null
var barge: RefCounted = null
## A knock in flight: the push left to give (toon knockback), spent over KitAbilities.KNOCK_SECONDS
var knock_push: Vector3 = Vector3.ZERO
var knock_left: float = 0.0
## Effects on this unit, seconds left: Boarding Party (capture 2x, pace +15 %), Pepper Pot (pace -25 %, spread +50 %)
var party_left: float = 0.0
var pepper_left: float = 0.0
## Role wave, contract 2: staggered for so long (KitAbilities.stagger): no shot, no tool, E or Q; the body still moves
var stagger_left: float = 0.0
## Lane deadeye: seconds of Stealth left (SlipAway)
var cloak_left: float = 0.0
## Lane deadeye: seconds until the next knife stab, and what is left of a lunge's dash (Knife)
var stab_left: float = 0.0
var lunge_push: Vector3 = Vector3.ZERO
## Lane cutlass: the Corsair's Q run (CutlassRun.Run), or null
var cutlass: RefCounted = null

func _ready() -> void:
	unit = get_parent() as BaseCharacter
	process_physics_priority = 100
	unit.respawned.connect(_on_respawned)
	unit.health_component.died.connect(func(_killer: Node) -> void:
		pull = null
		barge = null)
	tool_used.connect(func(id: StringName) -> void: ToolClips.used(unit, id)) # feature install, kitfeel: the gesture and the cue
	gadget_used.connect(func(_id: StringName) -> void: ToolClips.used(unit, role.id, ToolClips.Slot.GADGET))
	moment_used.connect(func(_id: StringName) -> void: ToolClips.used(unit, role.id, ToolClips.Slot.MOMENT))

func set_role(def: RoleDef) -> void:
	if unit == null:
		unit = get_parent() as BaseCharacter
	if def != role:
		moment_charge = 0.0 # another role's moment starts empty
	role = def
	next_role = null
	RoleLook.wear(unit, def.id if def else &"") # feature install: the role's own body (scripts/roles/role_look.gd)
	RoleWear.dress(unit, def)
	if def:
		RoleBody.apply(unit, def.id) # D20: health, pace, weapons (scripts/roles/role_body.gd)
	role_changed.emit(def)

## Seconds until the tool is ready again (0: ready)
func ready_in() -> float:
	return maxf(0.0, tool_cooldown)

## Uses the role's tool along a ray (the crosshair's, or a bot's line to what it means). True when it did
## something: only then is the cooldown spent.
func use_tool(origin: Vector3, direction: Vector3) -> bool:
	if role == null or tool_cooldown > 0.0 or unit.health_component.is_dead or pull != null or stagger_left > 0.0:
		return false
	if Flare.locks(unit): # lane deadeye: a foe's Blackout stands here (D-11)
		return false
	if not RoleTools.use(self, origin, direction.normalized()):
		return false
	tool_cooldown = role.tool_cooldown * UnitPerks.slot_scale(unit, PerkDef.SLOT_TOOL) # lane perkpick: the holder's own tool-slot card (Long Rope, Keen Eye)
	tool_uses += 1
	tool_used.emit(role.id)
	return true

func _physics_process(delta: float) -> void:
	respec_wait = maxf(0.0, respec_wait - delta)
	if unit.health_component.is_dead:
		return
	tool_cooldown = maxf(0.0, tool_cooldown - delta)
	if pull and pull.step(unit, delta):
		pull = null
	KitAbilities.step(self, delta)

## Seconds until the gadget is ready again (0: ready)
func gadget_ready_in() -> float:
	return maxf(0.0, gadget_cooldown)

## The big moment is full and can be used
func moment_ready() -> bool:
	return role != null and role.moment != null and moment_charge >= role.moment.charge

## Adds charge to the big moment (KitCharge: kills, assists, captures, heals, spots, tool uses)
func add_charge(points: float) -> void:
	if role == null or role.moment == null or points <= 0.0:
		return
	moment_charge = minf(role.moment.charge, moment_charge + points)
	if first_full_at < 0.0 and moment_ready():
		first_full_at = alive_clock

## Button 2 (E): the role's gadget along a ray. True when it did something: only then is the cooldown spent.
func use_gadget(origin: Vector3, direction: Vector3) -> bool:
	if role == null or role.gadget == null or gadget_cooldown > 0.0 or unit.health_component.is_dead or pull != null or barge != null or stagger_left > 0.0:
		return false
	if Flare.locks(unit): # lane deadeye: a foe's Blackout stands here (D-11)
		return false
	if not KitAbilities.use_gadget(self, origin, direction.normalized()):
		return false
	gadget_cooldown = role.gadget.cooldown * KitAbilities.cooldown_scale(self)
	gadget_uses += 1
	gadget_used.emit(role.gadget.id)
	return true

## Button 3 (Q): the role's big moment, when full. True when it was used (the charge is spent).
func use_moment(origin: Vector3, direction: Vector3) -> bool:
	if CutlassRun.end_by_q(self): return false # lane cutlass: Q in the run ends it (nothing comes back)
	if not moment_ready() or unit.health_component.is_dead or pull != null or stagger_left > 0.0:
		return false
	if Flare.locks(unit): # lane deadeye: a foe's Blackout stands here (D-11)
		return false
	if not KitAbilities.use_moment(self, origin, direction.normalized()):
		return false
	moment_charge = 0.0
	UnitPerks.moment_drill(self) # lane perkpick: Boarding Drill, whatever the moment is
	moment_uses += 1
	moment_used.emit(role.moment.id)
	return true

func _on_respawned() -> void:
	pull = null
	tool_cooldown = 0.0
	gadget_cooldown = 0.0
	barge = null
	knock_left = 0.0
	party_left = 0.0
	pepper_left = 0.0
	stagger_left = 0.0
	cloak_left = 0.0
	stab_left = 0.0
	lunge_push = Vector3.ZERO
	# play-test 2 (a): only a bot picks for itself. A seat a human took online keeps the bot's flag until the human
	# picks (RoleNet.on_pick), and was moved to the "missing" role at every respawn; a human keeps the role it played.
	if auto_pick and BotTag.is_bot(unit):
		next_role = RolePicker.pick(unit, unit.get_tree().get_nodes_in_group("characters"))
	if next_role and next_role != role:
		set_role(next_role)
	next_role = null

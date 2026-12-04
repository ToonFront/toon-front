class_name CapturePoint
extends Node3D
# One conquest flag (PRD section 4.3): who stands in the zone, the capture progress, the owner.
# The cloth on the pole and the ring on the ground show the state; state_changed tells the HUD.

enum OwnerTeam { NEUTRAL = 0, BLUE = 1, RED = 2 }

signal ownership_changed(new_owner: OwnerTeam, old_owner: OwnerTeam)
## Owner, progress or contest changed since the last frame
signal state_changed()

@export var point_id: String = "alpha"
@export var point_name: String = "Pier Outpost"
@export var short_name: String = "A"

# PRD Section 4.3 constants
const CAPTURE_RADIUS: float = 7.5
const CAPTURE_TIME_BASE: float = 8.0 # seconds for 1 unit
const ACCEL_PER_UNIT: float = 0.25 # +25% per teammate
const MAX_ACCEL_UNITS: int = 3

const NEUTRAL_COLOR := Color(0.7, 0.7, 0.7)
const BLUE_COLOR := Color(0.15, 0.35, 0.85)
const RED_COLOR := Color(0.85, 0.15, 0.15)
const CONTESTED_COLOR := Color(1.0, 0.8, 0.1)
const FLAG_LOW: float = 2.0
const FLAG_HIGH: float = 7.0

var current_owner: OwnerTeam = OwnerTeam.NEUTRAL
var capture_progress: float = 0.0 # -100.0 (Red) to +100.0 (Blue)
var is_contested: bool = false
## Capture speed per team, indexed by OwnerTeam (a team perk sets it: scripts/perks/)
var team_capture_scale: Array[float] = [1.0, 1.0, 1.0]
## Which teams may capture at all, indexed by OwnerTeam (a mode owns it: Harbour Siege bars the enemy; perks own the scale)
var team_can_capture: Array[bool] = [true, true, true]
## Seconds a team's capture of this flag stands still, indexed by OwnerTeam (a Shoulder Barge sets it: scripts/roles/barge_shove.gd)
var team_pause: Array[float] = [0.0, 0.0, 0.0]

var blue_occupants: Array[BaseCharacter] = []
var red_occupants: Array[BaseCharacter] = []

var flag_material := StandardMaterial3D.new() # per-instance: the scene's material resource is shared by all flags
var ring_material := StandardMaterial3D.new()

var _announced: Array = [] # the state the last state_changed told about

@onready var flag_mesh: MeshInstance3D = get_node_or_null("FlagMesh")
@onready var ring_mesh: MeshInstance3D = get_node_or_null("ZoneRing")
@onready var area: Area3D = get_node_or_null("Area3D")

static func owner_for_team(team: BaseCharacter.Team) -> OwnerTeam:
	return OwnerTeam.BLUE if team == BaseCharacter.Team.BLUE else OwnerTeam.RED

static func color_of(flag_owner: OwnerTeam) -> Color:
	match flag_owner:
		OwnerTeam.BLUE:
			return TeamPalette.shade(BLUE_COLOR, BaseCharacter.Team.BLUE)
		OwnerTeam.RED:
			return TeamPalette.shade(RED_COLOR, BaseCharacter.Team.RED)
	return NEUTRAL_COLOR

func _ready() -> void:
	add_to_group("capture_points")
	flag_material.albedo_color = NEUTRAL_COLOR
	flag_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_material.albedo_color = NEUTRAL_COLOR
	if flag_mesh:
		flag_mesh.set_surface_override_material(0, flag_material)
	if ring_mesh:
		ring_mesh.set_surface_override_material(0, ring_material)
	if area:
		area.body_entered.connect(_on_body_entered)
		area.body_exited.connect(_on_body_exited)

func _on_body_entered(body: Node3D) -> void:
	var unit := body as BaseCharacter
	if unit == null:
		return
	var side := blue_occupants if unit.team == BaseCharacter.Team.BLUE else red_occupants
	if not side.has(unit):
		side.append(unit)

func _on_body_exited(body: Node3D) -> void:
	if body is BaseCharacter:
		blue_occupants.erase(body)
		red_occupants.erase(body)

## The live units of the team that owns `flag_owner`'s colour standing in the zone
func occupants_of(flag_owner: OwnerTeam) -> Array[BaseCharacter]:
	match flag_owner:
		OwnerTeam.BLUE:
			return blue_occupants
		OwnerTeam.RED:
			return red_occupants
	return []

## The team whose progress is moving right now (NEUTRAL when nobody is capturing or the zone is contested)
func capturing_team() -> OwnerTeam:
	var blue := BigMoment.counted(blue_occupants) # lane moments: as _process counts them
	if is_contested or (blue == 0 and BigMoment.counted(red_occupants) == 0):
		return OwnerTeam.NEUTRAL
	return OwnerTeam.BLUE if blue > 0 else OwnerTeam.RED

func _process(delta: float) -> void:
	# Filter dead bodies
	blue_occupants = blue_occupants.filter(func(c: BaseCharacter) -> bool: return is_instance_valid(c) and not c.health_component.is_dead)
	red_occupants = red_occupants.filter(func(c: BaseCharacter) -> bool: return is_instance_valid(c) and not c.health_component.is_dead)

	var blue_count := BigMoment.counted(blue_occupants) # lane moments: a unit in a foe's pepper cloud does not count
	var red_count := BigMoment.counted(red_occupants)
	is_contested = blue_count > 0 and red_count > 0

	if not is_contested and (blue_count > 0 or red_count > 0):
		var count := maxi(blue_count, red_count)
		var speed_multiplier := 1.0 + clampi(count - 1, 0, MAX_ACCEL_UNITS - 1) * ACCEL_PER_UNIT
		speed_multiplier *= Roles.capture_scale(blue_occupants if blue_count > 0 else red_occupants) # a Boarder in the zone (scripts/roles/)
		speed_multiplier *= UnitPerks.best(blue_occupants if blue_count > 0 else red_occupants, "capture_rate_scale") # Heave-Ho, its holder's own (scripts/perks/unit_perks.gd)
		var change := (100.0 / CAPTURE_TIME_BASE) * speed_multiplier * delta * team_capture_scale[OwnerTeam.BLUE if blue_count > 0 else OwnerTeam.RED]
		change *= float(team_can_capture[OwnerTeam.BLUE if blue_count > 0 else OwnerTeam.RED])
		change *= float(team_pause[OwnerTeam.BLUE if blue_count > 0 else OwnerTeam.RED] <= 0.0)
		change *= float(not BigMoment.ring_burns(get_tree(), global_position, BaseCharacter.Team.BLUE if blue_count > 0 else BaseCharacter.Team.RED)) # lane moments: a foe's barrel fire on the ring
		var prev_owner := current_owner

		if blue_count > 0:
			capture_progress = minf(100.0, capture_progress + change)
			if capture_progress >= 100.0:
				current_owner = OwnerTeam.BLUE
			elif capture_progress > 0.0 and current_owner == OwnerTeam.RED:
				current_owner = OwnerTeam.NEUTRAL
		else:
			capture_progress = maxf(-100.0, capture_progress - change)
			if capture_progress <= -100.0:
				current_owner = OwnerTeam.RED
			elif capture_progress < 0.0 and current_owner == OwnerTeam.BLUE:
				current_owner = OwnerTeam.NEUTRAL

		if current_owner != prev_owner:
			ownership_changed.emit(current_owner, prev_owner)

	for side in 3: team_pause[side] = maxf(0.0, team_pause[side] - delta)
	var state := [current_owner, capture_progress, is_contested]
	if state != _announced:
		_announced = state
		state_changed.emit()
	update_visuals()

func update_visuals() -> void:
	var shown := CONTESTED_COLOR if is_contested else color_of(current_owner)
	if flag_mesh:
		# The cloth rises from 2 m to 7 m as the capture nears 100 %
		flag_mesh.position.y = lerpf(FLAG_LOW, FLAG_HIGH, absf(capture_progress) / 100.0)
		flag_material.albedo_color = shown
	# The ring on the ground shows who is taking the zone while the cloth still shows who holds it
	var taking := capturing_team()
	ring_material.albedo_color = color_of(taking) if taking != OwnerTeam.NEUTRAL and taking != current_owner else shown

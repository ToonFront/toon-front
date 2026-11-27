class_name Footsteps
extends Node
# A unit's footfalls: when they fall, what they fall on, how they sound.
# When: on a skinned model, at the clip's own foot contacts, so a step sounds when a foot is seen to land, at any
# clip speed. Each foot keeps its own floor (the lowest it gets in the clip): it is armed when it lifts LIFT_M above
# that floor, and it lands when it comes back within PLANT_M of it. (Comparing the two feet does not work: the
# rifle run carries both feet low, and a swinging foot passes the planted one long before it lands.) A model
# without feet bones steps every STEP_LENGTH_M of ground instead. Never in the air, standing still or dead.
# On what: SurfaceLookup under the landing foot. How: one of that surface's variants (never the same one twice in a
# row), on the unit's own 3D voice, so another unit's steps come from where it walks; the player's own are quieter.

## A foot came down
signal stepped(surface: StringName, at: Vector3)

const STREAMS := {
	&"sand": [preload("res://assets/audio/steps/step_sand_1.wav"), preload("res://assets/audio/steps/step_sand_2.wav"),
		preload("res://assets/audio/steps/step_sand_3.wav"), preload("res://assets/audio/steps/step_sand_4.wav")],
	&"grass": [preload("res://assets/audio/steps/step_grass_1.wav"), preload("res://assets/audio/steps/step_grass_2.wav"),
		preload("res://assets/audio/steps/step_grass_3.wav"), preload("res://assets/audio/steps/step_grass_4.wav")],
	&"wood": [preload("res://assets/audio/steps/step_wood_1.wav"), preload("res://assets/audio/steps/step_wood_2.wav"),
		preload("res://assets/audio/steps/step_wood_3.wav"), preload("res://assets/audio/steps/step_wood_4.wav")],
	&"stone": [preload("res://assets/audio/steps/step_stone_1.wav"), preload("res://assets/audio/steps/step_stone_2.wav"),
		preload("res://assets/audio/steps/step_stone_3.wav"), preload("res://assets/audio/steps/step_stone_4.wav")],
}
## Each surface's level on another unit (decibels on the voice); a deck is louder than sand
## Stone at -5.5 (was -13): its samples are quieter than wood's, and GAME_DESIGN 7.3 hears steps about 20 m on wood and
## stone (12 m on sand); at -13 stone carried 8.5 m. Measured by SoundCues.step_range_m (tests/suites/moves.gd).
const GAIN_DB := {&"sand": -13.0, &"grass": -14.0, &"wood": -11.0, &"stone": -5.5}
## The player's own steps are this much quieter than another unit's on the same ground
const OWN_STEP_DB: float = -5.0
const MOVING_STATES: Array[StringName] = [&"walk", &"back", &"strafe_l", &"strafe_r"]
## A foot is in the air once it is this far above its floor, and down again within PLANT_M of it (metres)
const LIFT_M: float = 0.05
const PLANT_M: float = 0.025
## A foot's floor creeps up this fast while the foot is in the air, so it follows a clip that changes (metres/s)
const FLOOR_CREEP_M_PER_S: float = 0.03
## Two footfalls are never closer than this (seconds)
const MIN_STEP_GAP_S: float = 0.14
## A model without feet bones: ground covered between two footfalls at a run
const STEP_LENGTH_M: float = 2.3

## Footfalls so far, the surface of the latest one and how high its foot stood above the unit's feet in the clip
## (the checks read them)
var steps_taken: int = 0
var last_surface: StringName = &""
var last_foot_height: float = 0.0
var last_foot: int = -1 # 0 left, 1 right (-1: a model without feet bones)

var _unit: BaseCharacter = null
var _visual: CharacterVisual = null
var _skeleton: Skeleton3D = null
var _feet: Array[int] = [] # left, right
var _floor: Array[float] = [INF, INF] # each foot's floor: the lowest it gets in the clip (height above the unit's feet)
var _armed: Array[bool] = [false, false] # each foot has lifted since it last landed
var _since_step: float = 1.0
var _odometer: float = 0.0
var _last_variant: int = -1
var _rng := RandomNumberGenerator.new() # never the global generator: a seeded match must not shift

static func attach(visual: CharacterVisual, unit: BaseCharacter) -> Footsteps:
	var feet := Footsteps.new()
	feet.name = "Footsteps"
	feet._unit = unit
	feet._visual = visual
	feet._rng.seed = hash(unit.character_name) + 7 * int(unit.team)
	var skeletons := visual.model.find_children("*", "Skeleton3D", true, false)
	if not skeletons.is_empty() and visual.skin.bone_prefix != "":
		var skeleton := skeletons[0] as Skeleton3D
		var left := skeleton.find_bone(visual.skin.bone_prefix + "LeftFoot")
		var right := skeleton.find_bone(visual.skin.bone_prefix + "RightFoot")
		if left >= 0 and right >= 0:
			feet._skeleton = skeleton
			feet._feet = [left, right]
	visual.add_child(feet)
	return feet

## True when steps follow the clip's foot contacts (a skinned model), false when they follow the ground covered
func by_contacts() -> bool:
	return _skeleton != null

func _process(delta: float) -> void:
	_since_step += delta
	var alive := not _unit.health_component.is_dead
	if not alive or not _unit.is_on_floor() or not _visual.locomotion_state() in MOVING_STATES:
		_armed = [false, false] # a foot must be seen to lift before it can land
		_odometer = 0.0
		return
	if _skeleton:
		for i in 2:
			var foot := _foot(i)
			_floor[i] = minf(_floor[i] + FLOOR_CREEP_M_PER_S * delta, foot.y)
			if foot.y > _floor[i] + LIFT_M:
				_armed[i] = true
			elif _armed[i] and foot.y < _floor[i] + PLANT_M:
				_armed[i] = false
				if _since_step >= MIN_STEP_GAP_S:
					last_foot = i
					_step(foot)
	else:
		_odometer += Vector2(_unit.velocity.x, _unit.velocity.z).length() * delta
		if _odometer >= STEP_LENGTH_M:
			_odometer = 0.0
			_step(_unit.global_position)

# A foot's place: x and z in the world, y its height above the unit's feet as the clip poses it (the clip knows no
# slope, so neither does a contact)
func _foot(i: int) -> Vector3:
	var world := _skeleton.global_transform * _skeleton.get_bone_global_pose(_feet[i]).origin
	return Vector3(world.x, world.y - _unit.global_position.y, world.z)

func _step(foot: Vector3) -> void:
	last_foot_height = foot.y
	var at := Vector3(foot.x, _unit.global_position.y, foot.z)
	var surface := SurfaceLookup.at(_unit.get_world_3d().direct_space_state, at)
	if surface == &"":
		surface = SurfaceLookup.DEFAULT
	var variants: Array = STREAMS[surface]
	var pick := _rng.randi_range(0, variants.size() - 1)
	if _last_variant >= 0:
		pick = _rng.randi_range(0, variants.size() - 2)
		if pick >= _last_variant:
			pick += 1 # never the same variant twice in a row
	_last_variant = pick
	var level: float = GAIN_DB[surface] + (OWN_STEP_DB if _unit.is_player_controlled() else 0.0)
	_visual.play_sfx(variants[pick], level, _rng.randf_range(0.93, 1.08))
	_since_step = 0.0
	steps_taken += 1
	last_surface = surface
	stepped.emit(surface, at)

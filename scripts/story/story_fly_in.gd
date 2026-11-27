class_name StoryFlyIn
extends Node3D
# The opening shot (GAME_DESIGN pillar 6, lane story): a camera flight of DURATION seconds from the sea in front of the
# harbour (the flagship's side: the commander's bath is out there) to the player's shoulder, where it hands the view to
# the player's own camera. Any key, button, tap or a real mouse move ends it at once, and the input still reaches the
# game: the fly-in never takes control away and never waits for anything.
# Display only. It owns its own Camera3D, reads the player's camera and the map's data, and writes nothing the match
# reads: no unit, no RNG draw, no clock (tests/suites/story_fly_in.gd: the match state after it is byte-equal to a
# run without it). Offline only: online the match is already running and the server never runs it (StoryLayer).

signal ended(skipped: bool)

## Seconds of the flight (the brief: it ends 4.0 s or less after the match starts; 3.9 leaves the frame that ends it)
const DURATION: float = 3.9
## Where the flight starts, from the player's team's side of the map: this far out to sea past the south waterline,
## this high, and this share of the way from the map's middle toward the team's camp
const SEA_OUT: float = 38.0
const START_UP: float = 26.0
const CAMP_SHARE: float = 0.55
## The last share of the flight turns from looking at the player to the player's own camera's view
const TURN_FROM: float = 0.62
const START_FOV: float = 50.0
## A mouse move this long (px) in one event is a player taking the view
const MOVE_SKIP_PX: float = 6.0

var camera: Camera3D = null
var target: Camera3D = null
var unit: Node3D = null
var t: float = 0.0
var active: bool = false
var skipped: bool = false
var _from: Transform3D = Transform3D.IDENTITY

## Starts the flight to `player_camera` (the player's own camera) behind `player`. Returns null when there is no camera
static func begin(parent: Node, player: Node3D, player_camera: Camera3D, def: MapDef, team: int) -> StoryFlyIn:
	if player == null or player_camera == null or not player_camera.is_inside_tree():
		return null
	var fly := StoryFlyIn.new()
	fly.name = "StoryFlyIn"
	fly.unit = player
	fly.target = player_camera
	parent.add_child(fly)
	fly._from = start_pose(def, team, player.global_position)
	fly.camera.global_transform = fly._from
	fly.camera.fov = START_FOV
	fly.camera.make_current()
	fly.active = true
	return fly

## The first frame: out at sea on the team's side, looking at the player
static func start_pose(def: MapDef, team: int, at: Vector3) -> Transform3D:
	var south := def.play_south if def else 45.0
	var camp := (def.blue_camp if team == 0 else def.red_camp) if def else Vector3(-70.0 if team == 0 else 70.0, 0.0, 0.0)
	var from := Vector3(camp.x * CAMP_SHARE, START_UP, south + SEA_OUT)
	return Transform3D(Basis.IDENTITY, from).looking_at(at + Vector3.UP * 1.4, Vector3.UP)

func _init() -> void:
	camera = Camera3D.new()
	camera.name = "FlyInCamera"
	add_child(camera)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # a pause menu opened mid-flight must not strand the view here

## The pose at share `x` (0..1) of the flight, toward the player's camera as it is now
func pose_at(x: float) -> Transform3D:
	var end := target.global_transform
	var e := smoothstep(0.0, 1.0, x)
	var look_at_point := unit.global_position + Vector3.UP * 1.4 if is_instance_valid(unit) else end.origin
	# a curve: out over the harbour first, then down behind the shoulder
	var p0 := _from.origin
	var p3 := end.origin
	var p1 := p0.lerp(p3, 0.35) + Vector3.UP * 6.0
	var p2 := p3 + (end.basis.z * 7.0) + Vector3.UP * 3.0
	var u := 1.0 - e
	var pos := u * u * u * p0 + 3.0 * u * u * e * p1 + 3.0 * u * e * e * p2 + e * e * e * p3
	var watch := Basis.looking_at(look_at_point - pos, Vector3.UP) if pos.distance_to(look_at_point) > 0.3 else end.basis
	var turn := smoothstep(TURN_FROM, 1.0, x)
	var basis := Basis(watch.get_rotation_quaternion().slerp(end.basis.get_rotation_quaternion(), turn))
	return Transform3D(basis, pos)

func _process(delta: float) -> void:
	if not active:
		return
	if not is_instance_valid(target) or not target.is_inside_tree():
		finish(true)
		return
	t += delta
	var x := clampf(t / DURATION, 0.0, 1.0)
	camera.global_transform = pose_at(x)
	camera.fov = lerpf(START_FOV, target.fov, smoothstep(TURN_FROM, 1.0, x))
	if x >= 1.0:
		finish(false)

## Hands the view back to the player's camera (the flight ran out, or the player took over)
func finish(was_skipped: bool) -> void:
	if not active:
		return
	active = false
	skipped = was_skipped
	if is_instance_valid(target) and target.is_inside_tree():
		target.make_current()
	ended.emit(was_skipped)
	queue_free()

## Any press, tap or a real mouse move ends the flight; the event is not consumed, so it also acts in the game
func _input(event: InputEvent) -> void:
	if active and is_skip(event):
		finish(true)

static func is_skip(event: InputEvent) -> bool:
	if event is InputEventKey:
		return (event as InputEventKey).pressed and not (event as InputEventKey).echo
	if event is InputEventMouseButton or event is InputEventScreenTouch or event is InputEventJoypadButton:
		return event.is_pressed()
	if event is InputEventMouseMotion:
		return (event as InputEventMouseMotion).relative.length() >= MOVE_SKIP_PX
	if event is InputEventJoypadMotion:
		return absf((event as InputEventJoypadMotion).axis_value) > 0.5
	return false

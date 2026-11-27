class_name Minimap
extends Control
# The corner map. Its picture is the real map seen from straight above, rendered ONCE when the match starts (an
# orthographic camera in a SubViewport, the image kept, the viewport freed at once): after that a frame costs only
# this widget's few draw calls. On it: the flags in their owner's colour with the capture progress round them, the
# team-mates, the player's own arrow, and an enemy only for ENEMY_SHOWN_S after it fires. North is up.
# Where the map is and where its flags stand comes from MapReader.read: a new map needs nothing here.
# It sits in the top left corner, below anything it would cover there (the touch layer's pause button), and never
# reaches the top banner (place()). The pause menu's settings switch it off (FeelSettings.minimap_enabled).

const ENEMY_SHOWN_S: float = 2.0
const MARGIN: float = 16.0
const GAP: float = 8.0
## The widget's width: this share of the canvas width, within MIN_WIDTH and MAX_WIDTH
const WIDTH_SHARE: float = 0.17
const MIN_WIDTH: float = 140.0
const MAX_WIDTH: float = 260.0
## The picture's resolution (pixels a metre), at most MAX_PICTURE_PX on its long side
const PICTURE_PX_PER_M: float = 3.0
const MAX_PICTURE_PX: int = 640
const CAMERA_HEIGHT: float = 150.0
## Brightness, contrast and saturation applied to the picture once, after it is read: Forward+ draws the sunny
## sand pale from above; the Compatibility renderer of the web build draws it bright and saturated already
const PICTURE_BCS := Vector3(0.92, 1.3, 1.35)
const PICTURE_BCS_COMPATIBILITY := Vector3(0.95, 1.05, 0.9)
const FLAG_RADIUS: float = 7.0
const UNIT_RADIUS: float = 3.2
const ARROW_SIZE: float = 7.0
const FRAME_COLOR := Color(0.03, 0.05, 0.1, 0.55)
const EDGE_COLOR := Color(1.0, 1.0, 1.0, 0.55)
const ORDER_COLOR := Color(1.0, 0.95, 0.55) # the player's arrow colour: the squad order's marker is the player's too
const WATER_COLOR := Color(0.16, 0.36, 0.5, 0.75) # under the picture, and alone when there is none (headless)

## The top-down picture of the map (null until it is rendered, and where nothing can be drawn: a headless run)
var picture: Texture2D = null
## How many times the map was rendered (once a match)
var renders: int = 0
## The play area, world x and z
var extent := Rect2(-80, -50, 160, 100)
var flags: Array[CapturePoint] = []
## The flag the player's squad order points at (SquadCommand sets it): marked with a ring and an arrow. null = none.
var ordered_flag: CapturePoint = null

var _player: BaseCharacter = null
var _units: Array[BaseCharacter] = []
var _last_shot: Dictionary = {} # unit -> _clock when it last fired
var _clock: float = 0.0
var _avoid: Callable = Callable() # () -> Array[Rect2] of what this widget must not cover

## A widget for the match `game_manager` runs. `avoid` returns the canvas rectangles it must stay clear of.
static func create(game_manager: GameManager, avoid: Callable) -> Minimap:
	var map := Minimap.new()
	map.name = "Minimap"
	map.mouse_filter = Control.MOUSE_FILTER_IGNORE # display only: a click goes to the game
	map._avoid = avoid
	game_manager.unit_spawned.connect(map.track)
	game_manager.player_spawned.connect(func(p: Player) -> void: map._player = p)
	return map

func _ready() -> void:
	var layout := MapReader.read(self)
	extent = layout["extent"]
	flags.assign(layout["flags"])
	for node in get_tree().get_nodes_in_group("characters"):
		if node is BaseCharacter:
			track(node)
			if (node as BaseCharacter).is_player_controlled():
				_player = node
	get_viewport().size_changed.connect(relayout)
	relayout()
	visible = FeelSettings.minimap_enabled
	capture.call_deferred()

## Follows a unit: its place, and when it fires
func track(unit: BaseCharacter) -> void:
	if unit in _units:
		return
	_units.append(unit)
	for weapon in unit.weapons:
		weapon.shot_fired.connect(func(_blazing: bool) -> void: _last_shot[unit] = _clock)
	unit.tree_exiting.connect(_forget.bind(unit))

func _forget(unit: BaseCharacter) -> void:
	_units.erase(unit)
	_last_shot.erase(unit)

## Where the widget goes on a canvas of `canvas` size, for a map of `aspect` (width / height), clear of `avoid`:
## the top left corner; narrower when something stands to its right, lower when something is in the corner.
static func place(canvas: Vector2, aspect: float, avoid: Array) -> Rect2:
	var width := clampf(canvas.x * WIDTH_SHARE, MIN_WIDTH, MAX_WIDTH)
	var at := Vector2(MARGIN, MARGIN)
	var rect := Rect2(at, Vector2(width, width / aspect))
	for attempt in 8:
		rect = Rect2(at, Vector2(width, width / aspect))
		var blocker: Variant = null
		for other: Rect2 in avoid:
			if rect.grow(GAP).intersects(other):
				blocker = other
				break
		if blocker == null:
			return rect
		var block: Rect2 = blocker
		if block.position.x >= at.x + MIN_WIDTH + GAP:
			width = block.position.x - GAP - at.x # it stands to the right: end the map before it
		else:
			at.y = block.end.y + GAP # it is in the corner: go below it
	return rect

## A world point on the widget (local coordinates), north up
static func to_widget(world: Vector3, area: Rect2, widget_size: Vector2) -> Vector2:
	var u := clampf((world.x - area.position.x) / area.size.x, 0.0, 1.0)
	var v := clampf((world.z - area.position.y) / area.size.y, 0.0, 1.0)
	return Vector2(u, v) * widget_size

## The picture's size in pixels for a play area
static func picture_size(area: Rect2) -> Vector2i:
	var px := area.size * PICTURE_PX_PER_M
	var shrink := minf(1.0, MAX_PICTURE_PX / maxf(px.x, px.y))
	return Vector2i(maxi(16, roundi(px.x * shrink)), maxi(16, roundi(px.y * shrink)))

## The camera that sees exactly the play area from above, north at the top of its picture
static func capture_camera(area: Rect2) -> Camera3D:
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = area.size.y
	camera.near = 1.0
	camera.far = CAMERA_HEIGHT + 50.0
	# looking down (-Y), screen up = north (-Z), screen right = east (+X)
	camera.transform = Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3(area.get_center().x, CAMERA_HEIGHT, area.get_center().y))
	return camera

func relayout() -> void:
	var canvas := get_viewport().get_visible_rect().size
	var avoid: Array = _avoid.call() if _avoid.is_valid() else []
	var rect := place(canvas, extent.size.x / maxf(1.0, extent.size.y), avoid)
	position = rect.position
	size = rect.size
	queue_redraw()

## Renders the picture once: the map from above without the units on it, then the viewport is gone
func capture() -> void:
	var viewport := SubViewport.new()
	viewport.name = "Capture"
	viewport.size = picture_size(extent)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	viewport.msaa_3d = Viewport.MSAA_2X
	var camera := capture_camera(extent)
	camera.environment = _plain_environment()
	viewport.add_child(camera)
	add_child(viewport)
	camera.make_current()
	# for one frame: no units on the map, and no long shadows across it (a plan reads better without them)
	var hidden: Array[Node3D] = []
	for node in get_tree().get_nodes_in_group("characters"):
		var unit := node as Node3D
		if unit and unit.visible:
			unit.visible = false
			hidden.append(unit)
	var shadowed: Array[Light3D] = []
	for node in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		var light := node as Light3D
		if light.shadow_enabled:
			light.shadow_enabled = false
			shadowed.append(light)
	await get_tree().process_frame
	var image: Image = null
	if DisplayServer.get_name() != "headless": # a headless engine draws nothing: there is no picture to read
		await RenderingServer.frame_post_draw
		image = viewport.get_texture().get_image()
	for unit in hidden:
		if is_instance_valid(unit):
			unit.visible = true
	for light in shadowed:
		if is_instance_valid(light):
			light.shadow_enabled = true
	picture = null
	if image != null and not image.is_empty():
		var bcs := PICTURE_BCS if RenderingServer.get_rendering_device() != null else PICTURE_BCS_COMPATIBILITY
		image.adjust_bcs(bcs.x, bcs.y, bcs.z)
		picture = ImageTexture.create_from_image(image)
	renders += 1
	viewport.queue_free()
	queue_redraw()

# The map's own light and sky, without its haze and glow: seen from 150 m up, fog would grey the whole picture
func _plain_environment() -> Environment:
	var world_env := get_tree().root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if world_env == null or world_env.environment == null:
		return null
	var plain := world_env.environment.duplicate() as Environment
	plain.fog_enabled = false
	plain.glow_enabled = false
	plain.volumetric_fog_enabled = false
	return plain

func _process(delta: float) -> void:
	_clock += delta
	if visible:
		queue_redraw()

func _draw() -> void:
	var area := Rect2(Vector2.ZERO, size)
	draw_rect(area.grow(3.0), FRAME_COLOR)
	draw_rect(area, WATER_COLOR)
	if picture:
		draw_texture_rect(picture, area, false, Color(1.0, 1.0, 1.0, 0.92))
	draw_rect(area, EDGE_COLOR, false, 1.5)
	var font := ThemeDB.fallback_font
	for flag in flags:
		if not is_instance_valid(flag):
			continue
		var at := to_widget(flag.global_position, extent, size)
		draw_circle(at, FLAG_RADIUS, CapturePoint.color_of(flag.current_owner).darkened(0.15))
		var share := absf(flag.capture_progress) / 100.0
		if share > 0.0:
			var toward := CapturePoint.BLUE_COLOR if flag.capture_progress > 0.0 else CapturePoint.RED_COLOR
			draw_arc(at, FLAG_RADIUS + 2.5, -PI / 2.0, -PI / 2.0 + TAU * share, 32, toward.lightened(0.35), 2.5, true)
		if flag.is_contested:
			draw_arc(at, FLAG_RADIUS + 5.0, 0.0, TAU, 32, CapturePoint.CONTESTED_COLOR, 1.5, true)
		if flag == ordered_flag:
			# the squad's objective: a ring in the player's own colour and an arrow pointing down at it
			draw_arc(at, order_marker_radius(), 0.0, TAU, 32, ORDER_COLOR, 2.0, true)
			var tip := at + Vector2(0.0, -order_marker_radius() - 1.0)
			draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(-4.5, -7.0), tip + Vector2(4.5, -7.0)]), ORDER_COLOR)
		var letter := flag.short_name
		var text_size := font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
		draw_string(font, at + Vector2(-text_size.x * 0.5, 3.6), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)
	var shown := shown_units()
	for unit: BaseCharacter in shown["mates"]:
		draw_circle(to_widget(unit.global_position, extent, size), UNIT_RADIUS, TeamPalette.color(unit.team).lightened(0.3))
	for unit: BaseCharacter in shown["enemies"]:
		var fade := 1.0 - (_clock - (_last_shot[unit] as float)) / ENEMY_SHOWN_S # an enemy fades out after its last shot
		draw_circle(to_widget(unit.global_position, extent, size), UNIT_RADIUS, Color(TeamPalette.color(unit.team).lightened(0.2), 0.35 + 0.65 * fade))
	if is_instance_valid(_player) and not _player.health_component.is_dead:
		var at := to_widget(_player.global_position, extent, size)
		var ahead := -_player.global_transform.basis.z
		var dir := Vector2(ahead.x, ahead.z).normalized() if Vector2(ahead.x, ahead.z).length() > 0.01 else Vector2.UP
		var side := Vector2(-dir.y, dir.x)
		var tip := at + dir * ARROW_SIZE
		draw_colored_polygon(PackedVector2Array([tip, at - dir * ARROW_SIZE * 0.6 + side * ARROW_SIZE * 0.7, at - dir * ARROW_SIZE * 0.25,
			at - dir * ARROW_SIZE * 0.6 - side * ARROW_SIZE * 0.7]), ORDER_COLOR)

## The radius of the ring round the ordered flag (outside the contested ring)
static func order_marker_radius() -> float:
	return FLAG_RADIUS + 8.0

## Which units the widget shows this frame (the checks read it): {mates, enemies} as arrays of units
func shown_units() -> Dictionary:
	var my_team: int = _player.team if is_instance_valid(_player) else BaseCharacter.Team.BLUE
	var mates := []
	var enemies := []
	for unit in _units:
		if not is_instance_valid(unit) or unit == _player or unit.health_component.is_dead:
			continue
		if unit.team == my_team:
			mates.append(unit)
		elif _last_shot.has(unit) and _clock - (_last_shot[unit] as float) <= ENEMY_SHOWN_S:
			enemies.append(unit)
	return {"mates": mates, "enemies": enemies}

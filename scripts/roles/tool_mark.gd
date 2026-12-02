class_name ToolMark
extends Control
# Feature kits, step 1: the role marker at the crosshair while button 1 would work (ToolAim says where). Drawn in 2D
# over the HUD from the camera's projection, so it costs no mesh and no asset:
#   hook  a hook over the ledge point          lens  a small spyglass below right of the aim point (an enemy to spot)
#   wall  the ghost of the wall in the world   pot   the heal ring on the ground where the pot would stand
# The wall is the one 3D piece (step 2, main's look): a depth-tested ghost box, so the Sapper's own body covers it,
# and a footprint outline on the ground where the bags will stand. A 2D box over the body read as a selection box.
# Presentation only: it reads the aim result RoleLayer hands it, never the sim.

const INK := Color(1.0, 0.97, 0.9, 0.95)
const GHOST := Color(1.0, 0.97, 0.9, 0.28)
const OUTLINE := Color(0.05, 0.06, 0.08, 0.85)
## The dark badge behind the hook: it reads on sand and on sky alike (main's reviewed: the thin glyph vanished on both)
const BADGE := Color(0.05, 0.06, 0.08, 0.72)
## The hook's height on screen, px at 720p (main's look: at least 24; a badge behind it for sand and sky)
const HOOK_PX: float = 40.0
## The ghost wall's alpha in the team colour (main's reviewed: the white 0.28 ghost was nearly invisible on sand)
const GHOST_ALPHA: float = 0.82
## How much the team colour is darkened for the ghost (a pale sand floor needs a dark ghost for 3:1; 0.6 measured
## 2.99:1 with the edge line, so darker, never more alpha: a foe behind must still show)
const GHOST_DARKEN: float = 0.75

## The lens mark (lane playui, P19: rings on the enemy read as a second crosshair): one glyph in a LENS_PX box whose
## corner stands LENS_OFF from the aim point. That is past LENS_CLEAR, and in the KO ring's diagonal gap, left of its word
const LENS_PX: float = 14.0
const LENS_OFF := Vector2(26.0, 26.0)
const LENS_CLEAR: float = 24.0 # nothing of the lens mark is drawn this near the aim point (canvas px)
const LENS_EASE_S: float = 0.15

## The player's team colour (RoleLayer sets it): the ghost wall is drawn in it
var team_colour: Color = Color(0.25, 0.5, 1.0)
const FOOT_BAR: float = 0.07

## &"" (nothing shown), &"hook", &"lens", &"wall", &"pot": the tests read it
var mark: StringName = &""
var at: Vector3 = Vector3.ZERO
var xform: Transform3D = Transform3D.IDENTITY
var _cam: Camera3D = null
## How much of the lens mark is drawn now, 0 to 1: it comes and goes over LENS_EASE_S
var lens_alpha: float = 0.0
## The wall's ghost and its footprint, in the world (shown only while the mark is &"wall")
var ghost: MeshInstance3D = null
var footprint: Node3D = null

func _init() -> void:
	name = "ToolMark"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	ghost = MeshInstance3D.new()
	ghost.name = "WallGhost"
	var box := BoxMesh.new()
	box.size = Sandbags.SIZE
	ghost.mesh = box
	ghost.material_override = _material(Color(team_colour.darkened(GHOST_DARKEN), GHOST_ALPHA))
	ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ghost.visible = false
	_edge_lines(ghost)
	add_child(ghost)
	footprint = Node3D.new()
	footprint.name = "WallFootprint"
	footprint.visible = false
	var half := Sandbags.SIZE * 0.5
	for side: Array in [[Vector3(0.0, 0.0, -half.z), Vector3(Sandbags.SIZE.x + FOOT_BAR, 0.03, FOOT_BAR)], [Vector3(0.0, 0.0, half.z), Vector3(Sandbags.SIZE.x + FOOT_BAR, 0.03, FOOT_BAR)],
			[Vector3(-half.x, 0.0, 0.0), Vector3(FOOT_BAR, 0.03, Sandbags.SIZE.z)], [Vector3(half.x, 0.0, 0.0), Vector3(FOOT_BAR, 0.03, Sandbags.SIZE.z)]]:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = side[1]
		bar.mesh = bm
		bar.material_override = _material(Color(OUTLINE, 1.0)) # a dark footprint: it reads on pale sand
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bar.position = side[0] + Vector3(0.0, 0.03, 0.0)
		footprint.add_child(bar)
	add_child(footprint)

## The ghost box's dark edge line (main's ruling for fix 3: an edge, not more alpha, so a foe behind still shows):
## the four top edges and the four upright edges; the footprint draws the bottom ones
func _edge_lines(box_node: MeshInstance3D) -> void:
	var half := Sandbags.SIZE * 0.5
	var t := FOOT_BAR
	var bars: Array = []
	for sz: float in [-half.z, half.z]:
		bars.append([Vector3(0.0, half.y, sz), Vector3(Sandbags.SIZE.x + t, t, t)])
	for sx: float in [-half.x, half.x]:
		bars.append([Vector3(sx, half.y, 0.0), Vector3(t, t, Sandbags.SIZE.z + t)])
		for sz: float in [-half.z, half.z]:
			bars.append([Vector3(sx, 0.0, sz), Vector3(t, Sandbags.SIZE.y, t)])
	for b: Array in bars:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = b[1]
		bar.mesh = bm
		bar.material_override = _material(Color(OUTLINE, 1.0))
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bar.position = b[0]
		box_node.add_child(bar)

static func _material(colour: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if colour.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA # depth-tested (no_depth_test off): a body in front covers it
	return m

## Shows the marker of an aim result (ToolAim.check), or hides it
func show_aim(result: Dictionary, cam: Camera3D) -> void:
	var was := mark
	mark = result.get("mark", &"") if result.get("ok", false) else &""
	at = result.get("at", Vector3.ZERO)
	xform = result.get("xform", Transform3D.IDENTITY)
	_cam = cam
	var wall := mark == &"wall"
	ghost.visible = wall
	footprint.visible = wall
	if wall:
		(ghost.material_override as StandardMaterial3D).albedo_color = Color(team_colour.darkened(GHOST_DARKEN), GHOST_ALPHA)
		ghost.global_transform = xform * Transform3D(Basis(), Vector3(0.0, Sandbags.SIZE.y * 0.5, 0.0))
		footprint.global_transform = xform
	if mark != &"" or was != &"":
		queue_redraw()

## The heal ring of a pot at `centre`, as world points
static func pot_ring(centre: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in 33:
		out.append(centre + Vector3(cos(k * TAU / 32.0), 0.05, sin(k * TAU / 32.0)) * StewPot.RADIUS)
	return out

func _process(delta: float) -> void:
	var next := move_toward(lens_alpha, 1.0 if mark == &"lens" else 0.0, delta / LENS_EASE_S)
	if next != lens_alpha:
		lens_alpha = next
		queue_redraw()

## The lens glyph's box, from the node's own corner (the aim point is the screen's middle)
func lens_rect() -> Rect2:
	return Rect2(size * 0.5 + LENS_OFF, Vector2.ONE * LENS_PX)

## Where it draws now: the lens glyph beside the aim point, or the badge at the place (the pot's ring lies on the
## ground, in the world)
func drawn_rects() -> Array:
	if lens_alpha > 0.0:
		return [Rect2(global_position + lens_rect().position, lens_rect().size)] + _badge_rects()
	return _badge_rects()

func _badge_rects() -> Array:
	if mark == &"" or mark == &"lens" or mark == &"wall" or _cam == null or not is_instance_valid(_cam) or _cam.is_position_behind(at):
		return []
	return [Rect2(_cam.unproject_position(at) - Vector2.ONE * HOOK_PX, Vector2.ONE * 2.0 * HOOK_PX)]

## The spyglass: the eyepiece low on the left, the wide end up on the right; a dark edge first, then the ink
func _draw_lens() -> void:
	var o := lens_rect().position
	var eye := o + Vector2(3.6, 10.4)
	var mid := o + Vector2(6.6, 7.4)
	var wide := o + Vector2(9.6, 4.4)
	var along := (wide - eye).normalized()
	for pass_ink: Array in [[OUTLINE, 2.0], [INK, 0.0]]:
		var col: Color = pass_ink[0]
		col.a *= lens_alpha
		var edge: float = pass_ink[1]
		draw_line(eye - along * edge * 0.5, mid, col, 1.8 + edge, true)
		draw_line(mid, wide + along * edge * 0.5, col, 3.8 + edge, true)

func _draw() -> void:
	if lens_alpha > 0.0:
		_draw_lens()
	if mark == &"" or _cam == null or not is_instance_valid(_cam) or _cam.is_position_behind(at):
		return
	var p := _cam.unproject_position(at)
	match mark:
		&"hook":
			# the shank down to the ledge, the bend and the barb: an outline pass first, then the ink
			var k := HOOK_PX / 26.0
			draw_circle(p + Vector2(-3.0 * k, -HOOK_PX * 0.5), HOOK_PX * 0.68, BADGE)
			for pass_ink: Array in [[OUTLINE, 8.0, 6.0], [INK, 4.5, 4.0]]:
				var col: Color = pass_ink[0]
				var w: float = pass_ink[1]
				var top := p + Vector2(0.0, -HOOK_PX)
				draw_line(top, p + Vector2(0.0, -6.0 * k), col, w, true)
				draw_arc(p + Vector2(-6.0 * k, -6.0 * k), 6.0 * k, 0.0, PI, 16, col, w, true)
				draw_line(p + Vector2(-12.0 * k, -6.0 * k), p + Vector2(-9.0 * k, -11.0 * k), col, w, true)
				draw_circle(top, pass_ink[2], col)
		&"lens":
			pass # drawn beside the aim point, eased (_draw_lens)
		&"wall":
			pass # drawn in the world: the ghost box and its footprint (show_aim)
		&"pot":
			var ring := PackedVector2Array()
			for w in pot_ring(at):
				if _cam.is_position_behind(w):
					return
				ring.append(_cam.unproject_position(w))
			draw_polyline(ring, INK, 2.0, true)
			draw_circle(p, 4.0, INK)

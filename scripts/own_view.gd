class_name OwnView
extends Node
# Own view (feature ownview, release blocker 2026-11-24): what the local player's own camera draws of their own unit. The
# rules hold only while the unit's own camera is the current one: a killcam, replay or cinema camera makes its own
# camera current, so every other view (and every other player) keeps the full look. Hit boxes, the shot line and the
# server never see any of it: the prop is a visual child of a bone, and the cull is one bit of the own camera's mask.
#   - PROP: the role prop (boarder ring and pole, cook pot, sapper shovel, lookout flag) is carried lower and leaned away
#     from the crosshair, about its spine mount, so no prop is the tallest thing next to the crosshair (target zone).
#     A pole or a shovel leaned flat reads as a broken rig (LOOK sheet, 2026-11-24): UPRIGHT_PROPS are re-mounted
#     spine-down instead (rolled UP_DEG about UP_PIVOT on the back: the tall end by the hip, nothing above the shoulders).
#   - LENS: only where framing cannot keep the own unit off the crosshair (the gun tip; the body and the role prop while
#     the unit crouches, rolls, mantles or is in the air: in the other states the carry keeps the prop clear) the own meshes thin out round the crosshair (shaders/own_dither.
#     gdshaderinc: nothing kept inside the aim ring, all from 12 % of the screen height), so a target behind them shows.
#     In stand, run, strafe, ADS, fire and reload the framing alone keeps the body clear: its lens is 0 there. The own
#     meshes get their own copy of each toon material and outline (ToonKit's are shared with every other unit).
#   - SHORT ARM: when a wall or the floor presses the spring arm shorter than HIDE_ARM_M (the pitch-up floor case), the
#     own camera stops drawing the own unit; it draws it again above SHOW_ARM_M (the usual third-person rule).
# CameraRig adds one of these to itself in _ready (only the local player has a CameraRig).

## The prop's carry in the own view, in the body frame of RoleWear (a 1.8 m body, feet at the origin)
const PROP_PIVOT := Vector3(0.0, 1.3, 0.0)
const PROP_LEAN_DEG: float = 70.0 # sweep 4 (c2): stand prop zone 14.7 -> 0.2 %, ads 32.5 -> 0.0 %, no prop px above the line
const PROP_DROP_M: float = 0.3
const PROP_SCALE: float = 1.0
const UPRIGHT_PROPS: Array[String] = ["lookout", "sapper"]
## Upright sweep (.runs/up_*.log, hip+ADS / crouch, both factions): kept pose prop zone 9.4-11.4 %, prop px above the
## crosshair line 1343-1662; spine-down 180 deg at 1.3 m: prop zone 0.0 %, none above (drop 0.9 m: 0.4-1.4 %, pa 0-48;
## tilted 160/200 deg: the shovel handle leans into the zone, 0.4-0.7 %). Look: .runs/look/up_abc_plain.png.
const UP_DEG: float = 180.0
const UP_PIVOT_M: float = 1.3
## Item 3 (feature ownview2, 2026-11-25): in strafe the stub above the pivot rose over the crosshair line (lookout 1-20 px,
## sapper 21-46 px on R0/L0), and the lookout's cloth hung 0.015-0.040 m above the feet (main's rule: >= 0.15 m). A drop
## alone clears the line but puts the cloth on the floor; more tilt lifts the cloth but the sapper's stub rises (p13).
## Scaled about the pivot, the stub comes down and the hanging end comes up: 0.7 and a 0.1 m drop clear the line on
## every steady state and keep every prop >= 0.257 m off the floor (p14_b; 0.8: smuggler lookout 0.138 m).
const UP_DROP_M: float = 0.1
const UP_SCALE: float = 0.7
## Per prop (scene file prefix): the spine-down roll stops this far short of up_deg, so the tall end swings toward the
## far-side hip, away from the camera side (2026-11-25: the lookout's cloth clears the floor by >= 0.15 m; pole
## y 0.98-2.62 in the body frame, its top 1.32 m above the pivot: ~30 deg lifts the end ~0.17 m). up_tilt_scale -1 flips it.
const UP_TILT_DEG := {"lookout": 30.0}
var up_tilt_scale: float = 1.0
## Looking up, the camera sits low behind the back: what is carried on the back at shoulder height rises above the
## crosshair line (the steady zone at the up cameras was the sapper's keg and the lookout's pole). The upright carry
## drops by this much more at PITCH_DROP_AT_DEG up (linear from level, none looking down). Upright props only: on the
## flat carry (the cook's pot, the boarder's ring) it pushed the pitch-up floor case's screen over 14 % (cook 13.1 ->
## 15.0-15.6 %, feature ownview2 r2) and those props were clear of the up-camera zone without it.
const PITCH_DROP_AT_DEG: float = 30.0
var pitch_drop_m: float = 0.2
var _up: float = 0.0
var _tilt: float = 0.0
## The share of own pixels kept inside the target zone and the aim ring (one pixel of the 4x4 dither)
## Crouched, framing cannot clear the body (solid zone 17.5 % at the crouch framing, .runs/cr15_*.log; every pull-back
## inside origin 1.05 m leaves >= 6 % or puts the body in the aim ring): the body takes the lens while crouched, out to
## this (screen heights), for every own copy
const CROUCH_LENS_OUT: float = 0.10 # item 5 (2026-11-25): the crouch zone bar is 8 %, so the lens narrows to keep the body drawn: 0.24 erased it (body solid 15-16 %); 0.10: solid 66-70 %, zone 5.0-5.8 % (0.12: solid 52-56 %)
## A wall behind the crouched player presses the arm shorter (item 6, main 23:54 2026-11-24: lens width linear in the
## arm length): the crouch lens widens linearly from CROUCH_LENS_OUT at the full crouch arm to this at SHOW_ARM_M.
## Sweep 2026-11-25 (crouch zone % with a wall 2.0/2.5/3.0/3.5/4.0 m behind, all 8 bodies, R0; .runs/w1_*, w2_*.log):
## off (0.10) 20.8-23.5/19.2-21.2/16.1-17.9/11.7-13.2/8.1-9.6; 0.35: 9.4-10.3/9.7-10.4/7.7-9.1/6.4-7.8/5.3-6.3;
## 0.45: 6.3-6.9/7.0-7.5/6.0-7.1/5.5-6.8/5.5-6.5; 0.55: 4.5-4.9/5.1-5.5/4.5-5.3/4.3-5.3/4.8-5.8. The smallest under the
## crouch bar (8 %) is 0.45; open-ground crouch body solid stays 71.3-73.5 % for every value (no wall: no widening).
const WALL_LENS_OUT: float = 0.45
const LENS_OUT: float = 0.12 # shaders/own_dither.gdshaderinc own_lens_out default
## The gun's fade reaches out to this (screen heights; never narrower than the body's lens): item 7
const GUN_LENS_OUT: float = 0.50
## The gun's outline never fades below this (item 7: a player must always see what they hold; at ads down
## the faded keg vanished; main's range 0.4-0.7). Centre crops (.runs/look/i7f_centre_crops.png): 0.4 reads at Ldown but
## is faint at Rdown on light ground, 0.5 reads at both; the sapper ads zone is the same for both (f3: Rdown 0.9-1.0 %,
## Ldown 2.1 % at 19.5:9, the gun's outline allowance at the down cams).
const GUN_OUTLINE_FLOOR: float = 0.5
const LENS_BLEND_S: float = 0.15 # the body's lens fades in and out over this, so a hop is not a pop
const LEAN_SPEED: float = 6.0 # per second: a shoulder swap (R3) rolls the prop over in about 0.3 s
## The short-arm cull: arm lengths in metres (hysteresis, so a pitch at the edge does not flicker)
const HIDE_ARM_M: float = 1.7 # pitch-up floor case: the arm bottoms at 1.58 m (screen 15-18 %); a wall 1.5 m behind a crouch: arm 1.30
const SHOW_ARM_M: float = 1.9
## The only render layer the own meshes are on while the own camera drops it (every other camera keeps the default mask,
## so it still draws them: the shadow stays too, lights keep their own mask)
const OWN_LAYER: int = 1 << 19
## The gun's meshes dither too (main, 22:18 2026-11-24): the drawn weapon is own pixels in the target zone and the ring
const GUN_PATH: String = "WeaponHolder"
## The own copies draw with a variant of the toon and outline shaders that holds the dither, built once from their code
## (OwnView.own_shader): the shared shaders have no discard, so no other surface loses early depth (the web renderer)
## or the default depth and shadow passes, and the shared files carry no own-view hunk.
## (preloaded and pasted in, not #included by path: a runtime shader's include would not make the file an export dependency)
const DITHER_INC: ShaderInclude = preload("res://shaders/own_dither.gdshaderinc")
const DITHER_CALL: String = "\n\tif (own_dropped(SCREEN_UV, FRAGCOORD.xy, VIEWPORT_SIZE, PROJECTION_MATRIX[3][3])) {\n\t\tdiscard;\n\t}"
## The gun's copies take the alpha variant instead (item 7, BRIEF 2026-11-25: "the gun tip near the crosshair fades
## softly, an alpha-blended copy, not the dither screen door"): the same kept share as ALPHA. The fill writes its depth
## even where it is faded, so the far side of its outline hull stays hidden behind it.
const ALPHA_CALL: String = "\n\tALPHA = own_alpha(SCREEN_UV, VIEWPORT_SIZE, PROJECTION_MATRIX[3][3]);"
const ALPHA_MODE: String = "depth_draw_always"
## The gun has no team outline (CharacterVisual outlines the model; WeaponHolder is its sibling), so a faded gun left
## nothing (main, item 7: "a player must always see what they hold"). The own gun gets an outline copy that draws only
## where the fill fades, up to GUN_OUTLINE_FLOOR, and never inside the aim ring: the faded gun reads as a line drawing. It draws after
## the fill (GUN_OUTLINE_PRIORITY), so the fill's depth hides the hull's far side and only the rim shows.
const ALPHA_CALL_OUTLINE: String = "\n\tALPHA = own_outline_alpha(SCREEN_UV, VIEWPORT_SIZE, PROJECTION_MATRIX[3][3]);"
const ALPHA_MODE_OUTLINE: String = "depth_draw_never"
const GUN_OUTLINE_PRIORITY: int = 1
const FRAGMENT: String = "void fragment() {"
static var _own_shaders := {}

var rig: CameraRig
var lean_deg: float = PROP_LEAN_DEG
var drop_m: float = PROP_DROP_M
var prop_scale: float = PROP_SCALE
var up_deg: float = UP_DEG
var up_pivot_m: float = UP_PIVOT_M
var up_drop_m: float = UP_DROP_M
var up_scale: float = UP_SCALE
var _prop: Node3D = null
var _rest := Transform3D()
var _lean: float = 0.0
var _hidden: bool = false
var _scan: int = 0
var _upright: bool = false
var _dither: Array[ShaderMaterial] = [] # the own copies and the own outlines
var _dither_group: Array[StringName] = [] # per copy: &"body", &"prop" or &"gun"
var _dither_set := PackedFloat32Array() # per copy: own_lens last written
var body_lens: float = 0.0
var tool_lens: float = 0.0 # the body's and the prop's lens while the role's tool clip plays
var crouch_lens_out: float = CROUCH_LENS_OUT
var wall_lens_out: float = WALL_LENS_OUT
var gun_lens_out: float = GUN_LENS_OUT
var _gun_lens_out: float = LENS_OUT
var gun_outline_floor: float = GUN_OUTLINE_FLOOR
var _gun_floor: float = -1.0
var _lens_out: float = LENS_OUT
var _dither_scan: int = 0

func _ready() -> void:
	rig = get_parent() as CameraRig
	process_priority = 100 # after the rig has moved the arm this frame

func _process(delta: float) -> void:
	if rig == null or rig.camera == null:
		return
	var own := rig.camera.is_current()
	_carry_prop(own, delta)
	_cull_short_arm(own)
	_dither_own(own, delta)

func _carry_prop(own: bool, delta: float) -> void:
	if _prop == null or not is_instance_valid(_prop) or not _prop.is_inside_tree():
		_prop = null
		_scan -= 1
		if _scan > 0:
			return
		_scan = 15 # a re-dress replaces the prop; look for the new one a few times a second, never every frame
		var unit := rig.get_parent()
		var found := unit.find_children(RoleWear.NODE_NAME, "Node3D", true, false) if unit else []
		if found.is_empty():
			return
		_prop = found[0] as Node3D
		_rest = _prop.transform
		_lean = 0.0
		var file := _prop.scene_file_path.get_file()
		_upright = UPRIGHT_PROPS.any(func(p: String) -> bool: return file.begins_with(p))
		_tilt = 0.0
		for k in UP_TILT_DEG:
			_tilt = UP_TILT_DEG[k] if file.begins_with(k) else _tilt
	_lean = move_toward(_lean, rig.shoulder_side if own else 0.0, LEAN_SPEED * delta)
	_up = clampf(rig.rotation.x / deg_to_rad(PITCH_DROP_AT_DEG), 0.0, 1.0)
	_prop.transform = _rest * (carry_upright(_lean) if _upright else carry(_lean))

## The own-view carry for a lean of `l` (1: over the right shoulder, -1: the left, 0: the full look): the top rolls
## toward the body's side of the screen (away from the crosshair), the prop drops and shrinks about its mount.
func carry(l: float) -> Transform3D:
	var k := absf(l)
	var s := lerpf(1.0, prop_scale, k)
	var roll := Basis(Vector3.BACK, deg_to_rad(lean_deg) * l).scaled(Vector3.ONE * s)
	return Transform3D(Basis.IDENTITY, PROP_PIVOT + Vector3(0.0, -drop_m * k, 0.0)) * Transform3D(roll, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -PROP_PIVOT)

## The own-view carry of an upright prop: rolled up_deg * l about its spine pivot (180: hung spine-down) and scaled
## about it, then dropped.
func carry_upright(l: float) -> Transform3D:
	var pivot := Vector3(0.0, up_pivot_m, 0.0)
	var roll := Basis(Vector3.BACK, deg_to_rad(up_deg - _tilt * up_tilt_scale) * l).scaled(Vector3.ONE * lerpf(1.0, up_scale, absf(l)))
	return Transform3D(Basis.IDENTITY, pivot + Vector3(0.0, -(up_drop_m + pitch_drop_m * _up) * absf(l), 0.0)) * Transform3D(roll, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -pivot)

func _cull_short_arm(own: bool) -> void:
	var arm := rig.spring_arm.get_hit_length()
	var hide := own and (arm < HIDE_ARM_M or (_hidden and arm < SHOW_ARM_M))
	if hide == _hidden:
		return
	_hidden = hide
	for node in rig.get_parent().find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if hide and gi.layers != OWN_LAYER:
			gi.set_meta(&"own_view_layers", gi.layers)
			gi.layers = OWN_LAYER
		elif not hide and gi.has_meta(&"own_view_layers"):
			gi.layers = gi.get_meta(&"own_view_layers")
			gi.remove_meta(&"own_view_layers")
	rig.camera.cull_mask = (rig.camera.cull_mask & ~OWN_LAYER) if hide else (rig.camera.cull_mask | OWN_LAYER)

## Gives the own body and prop meshes their own toon material copies (a re-dress brings new meshes: look again twice a
## second) and writes keep and side only when they change.
func _dither_own(own: bool, delta: float) -> void:
	var on := own and not _hidden
	if own:
		_dither_scan -= 1
		if _dither_scan <= 0:
			_dither_scan = 30
			_adopt_materials()
	var unit := rig.get_parent() as BaseCharacter
	var body_want := 1.0 if on and unit != null and body_needs_lens(unit) else 0.0
	body_lens = move_toward(body_lens, body_want, delta / LENS_BLEND_S) if on else 0.0
	var tool_want := 1.0 if on and unit != null and tool_needs_lens(unit) else 0.0
	tool_lens = move_toward(tool_lens, tool_want, delta / LENS_BLEND_S) if on else 0.0
	var near := maxf(body_lens, tool_lens)
	var want := {&"body": near, &"prop": near, &"gun": 1.0 if on else 0.0} # the carry keeps the prop clear
	var want_arm := rig.spring_arm.spring_length # the arm with nothing behind (it eases with the crouch and the aim)
	var pressed := clampf((want_arm - rig.spring_arm.get_hit_length()) / maxf(0.1, want_arm - SHOW_ARM_M), 0.0, 1.0)
	var out := lerpf(LENS_OUT, lerpf(crouch_lens_out, wall_lens_out, pressed), smoothstep(0.0, 1.0, rig._crouch)) if on else LENS_OUT
	var gun_out := maxf(out, gun_lens_out) if on else LENS_OUT
	var floor_on := gun_outline_floor if on else 0.0
	var out_changed := out != _lens_out or gun_out != _gun_lens_out or floor_on != _gun_floor
	_gun_floor = floor_on
	_lens_out = out
	_gun_lens_out = gun_out
	for i in _dither.size():
		if out_changed:
			_dither[i].set_shader_parameter(&"own_lens_out", gun_out if _dither_group[i] == &"gun" else out)
			if _dither_group[i] == &"gun" and _dither[i].has_meta(&"own_src"):
				_dither[i].set_shader_parameter(&"own_alpha_floor", floor_on)
		var lens: float = want[_dither_group[i]]
		if lens != _dither_set[i]:
			_dither_set[i] = lens
			_dither[i].set_shader_parameter(&"own_lens", lens)
		var src := own_src(_dither[i])
		if src:
			var colour = src.get_shader_parameter(&"outline_color")
			if colour != _dither[i].get_shader_parameter(&"outline_color"):
				_dither[i].set_shader_parameter(&"outline_color", colour)

## The states where no framing keeps the body off the crosshair: crouched (a short body under a low camera), a roll, a
## mantle, and the air (a jump or a fall pitches the body up into the aim).
static func body_needs_lens(unit: BaseCharacter) -> bool:
	return unit.crouching or not unit.is_on_floor() or Moves.of(unit) != null and (Moves.of(unit).is_rolling() or Moves.of(unit).is_mantling())

## The role tool (feature ownview2, 2026-11-25): the tool clip takes the prop off the back into the hands and swings it
## and the arms across the aim (the cook's pot at the crosshair: ring 0.44 %, the boarder's hook at Rup: 2.69 %), where
## no carry reaches it. Like a move, the body and the prop take the lens while the clip plays.
static func tool_needs_lens(unit: BaseCharacter) -> bool:
	var state = unit.get_node_or_null("RoleState") # RoleState.NODE_NAME; untyped: Roles here closes a load cycle (player_scene)
	var clip: StringName = state.role.tool_clip if state and state.role else &""
	var ap := unit.visual.animation_player if unit.visual else null
	return clip != &"" and ap != null and ap.current_animation == clip

## Gives the own body, prop and gun meshes their own toon material and outline copies, one group each (a re-dress
## brings new meshes: look again twice a second).
func _adopt_materials() -> void:
	var unit := rig.get_parent()
	var mats: Array[ShaderMaterial] = []
	var groups: Array[StringName] = []
	var gun_bare: Array[MeshInstance3D] = []
	var body_outline: ShaderMaterial = null
	for node in unit.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var at := String(unit.get_path_to(mi))
		if mi.mesh == null or not (mi.skin != null or at.contains(RoleWear.NODE_NAME) or at.begins_with(GUN_PATH)):
			continue
		var group: StringName = &"gun" if at.begins_with(GUN_PATH) else (&"prop" if at.contains(RoleWear.NODE_NAME) else &"body")
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s) as ShaderMaterial
			if mat == null or not (mat.shader == ToonKit.TOON_SHADER or mat.has_meta(&"own_view")) or own_shader(ToonKit.TOON_SHADER) == null:
				continue
			if not mat.has_meta(&"own_view"):
				var copy := mat.duplicate() as ShaderMaterial
				copy.set_meta(&"own_view", true)
				copy.shader = own_shader(ToonKit.TOON_SHADER, group == &"gun")
				if mi.material_override == mat:
					mi.material_override = copy
				else:
					mi.set_surface_override_material(s, copy)
				mat = copy
			if not mats.has(mat):
				mats.append(mat)
				groups.append(group)
		# one outline per unit (ToonKit.outline, recoloured when it burns): the body draws it on the own variant; the prop
		# and the gun get a copy each (their lens must leave the body's outline whole), kept in its colour every frame
		var outline := mi.material_overlay as ShaderMaterial
		if outline == null and group == &"gun":
			gun_bare.append(mi)
		if outline and own_shader(ToonKit.OUTLINE_SHADER):
			var src: ShaderMaterial = own_src(outline) if own_src(outline) else outline
			if src.shader == ToonKit.OUTLINE_SHADER:
				src.shader = own_shader(ToonKit.OUTLINE_SHADER)
			outline = src
			if group == &"body":
				body_outline = src
			else:
				outline = _outline_copy(src, group)
			mi.material_overlay = outline
			if not mats.has(outline):
				mats.append(outline)
				groups.append(group)
	if body_outline: # the bare gun meshes take the unit's outline as the gun's fading copy
		for mi in gun_bare:
			mi.material_overlay = _outline_copy(body_outline, &"gun")
			if not mats.has(mi.material_overlay):
				mats.append(mi.material_overlay)
				groups.append(&"gun")
	if mats != _dither or groups != _dither_group:
		_dither = mats
		_dither_group = groups
		_dither_set = PackedFloat32Array()
		_dither_set.resize(mats.size())
		_dither_set.fill(-1.0) # write the new set on this frame
		_lens_out = -1.0 # and its lens widths: a new copy holds the shader's default width until written (item 7)

## The prop's or the gun's copy of the unit's outline (src keeps it, one per group)
static func _outline_copy(src: ShaderMaterial, group: StringName) -> ShaderMaterial:
	var key := StringName("own_outline_" + group)
	if not src.has_meta(key):
		var copy := src.duplicate() as ShaderMaterial
		copy.set_meta(&"own_src", weakref(src)) # feature leaks: weak, src holds the copy: a strong pair is never freed
		copy.shader = own_shader(ToonKit.OUTLINE_SHADER, group == &"gun")
		if group == &"gun":
			copy.render_priority = GUN_OUTLINE_PRIORITY
		src.set_meta(key, copy)
	return src.get_meta(key)

## The own-view variant of a shared shader: its code with the dither include and, first in fragment(), the dither's
## discard. Null (and an error) when the code has no single fragment(): the own view then draws without the dither,
## and the ownview suite's own-camera check fails.
## alpha: the gun's variant (ALPHA_CALL and ALPHA_MODE, for the outline ALPHA_CALL_OUTLINE and ALPHA_MODE_OUTLINE, in place
## of the discard).
static func own_shader(base: Shader, alpha: bool = false) -> Shader:
	var key := [base, alpha]
	if _own_shaders.has(key):
		return _own_shaders[key]
	var own: Shader = null
	if base.code.count(FRAGMENT) == 1:
		own = Shader.new()
		var code := base.code
		if alpha:
			var mode := ALPHA_MODE_OUTLINE if base == ToonKit.OUTLINE_SHADER else ALPHA_MODE
			var at := code.find("render_mode ")
			if at >= 0:
				var end := code.find(";", at)
				code = code.substr(0, end) + ", " + mode + code.substr(end)
			else:
				code = code.replace("shader_type spatial;", "shader_type spatial;\nrender_mode %s;" % mode)
		var call := (ALPHA_CALL_OUTLINE if base == ToonKit.OUTLINE_SHADER else ALPHA_CALL) if alpha else DITHER_CALL
		own.code = code.replace(FRAGMENT, DITHER_INC.code + "\n" + FRAGMENT + call)
	else:
		push_error("OwnView: no single fragment() in %s: the own view draws without the dither" % base.resource_path)
	_own_shaders[key] = own
	return own

## The outline a prop's or gun's outline copy follows (null for any other material). The copy holds it weakly: the
## source holds the copy in its meta, and two materials that hold each other are never freed (feature leaks, 2026-11-25).
static func own_src(mat: Material) -> ShaderMaterial:
	if mat == null or not mat.has_meta(&"own_src"):
		return null
	var ref: Variant = mat.get_meta(&"own_src")
	return (ref.get_ref() if ref is WeakRef else ref) as ShaderMaterial

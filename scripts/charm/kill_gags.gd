class_name KillGags
extends Node3D
# Feature slapstick (showpiece pillar 2): every kill is a 1-second cartoon. When "sent packing" takes a beaten body in its
# puff (SentPacking, DeathClips.PUFF_S after the beat), a stand-in body leaves the puff on an arc AWAY from the killer,
# tumbles, drags a trail of dust blobs and ends as a four-point "ping" star in the sky. The stand-in is the victim's
# own body mesh (its role's body, its faction's coat and hat) in its bind pose, limbs wide, with the unit's own toon
# material: the real model is hidden at the puff, so one body is drawn, never two. The weapon that made the kill
# picks the gag (its arc, its sound) and the killer's role tool adds an accent sound:
#   plain_arc              a kill with no known weapon
#   blunderbuss_blowback   blown flat back SKID_M first, then up
#   keg_skyhigh            a keg burst (ArmsKeg, by VfxSheets.on_keg) or the keg mortar: straight up, twice as high
#   rifle_zip              a long flat line, the body stiff as a board
#   pepper_corkscrew       a corkscrew, spinning fast
#   pug_bounce             one hop on the ground, then up
#   accents (the killer's role): grapnel_twang, spyglass_pop, ladle_bell, sandbag_whump
#
# THE SIGNAL (for the clip scorer and any later reader): `gag_played(victim, killer, gag, accent)` fires once a kill,
# at the launch, and `gag_log` keeps a row for each: [match time, victim name, killer name, gag id, accent id, victim team].
# The ids are pure functions of what the recorder's KILL event already carries (the killer's weapon) plus the killer's
# role: KillGags.gag_for(weapon id, keg) and KillGags.accent_for(role id), usable with no node (a server, a replay).
#
# It is presentation on a unit that is already out: it moves no unit, reads no bone and draws from no generator the
# match uses; a match server has no CharmLayer and so no KillGags. Reduced motion: no flight (the hat on the ground
# says it, as before); the gag is still logged and heard.
# Size: a blob or a star farther than FAR_REF_M from the lens is drawn larger in step with its distance (FAR_GAIN_MAX
# at most), so the gag holds its share of the screen from 14 m to 63 m: it reads at 40 m (rubric B1) and is no wall of
# dust at 10 m (F3). The body itself is never enlarged by distance.
# Cost: a body in the air is one draw call (an unskinned mesh from a pool of nodes made at the start, in place of the
# skinned body the puff hid); every blob and star is a quad of one MultiMesh (shaders/kill_gag.gdshader): one more draw
# call and the one transparent surface. No particle, no light, and no node made after the start. Sounds come from a
# small pool of players on the bus "Gags".

signal gag_played(victim: Node, killer: Node, gag: StringName, accent: StringName)

const GROUP := "kill_gags"
const PLAIN: StringName = &"plain_arc"
const KEG: StringName = &"keg_skyhigh"
## weapon id (data/weapons/<id>.tres) -> gag id
const WEAPON_GAGS := {&"blunderbuss": &"blunderbuss_blowback", &"keg_mortar": KEG, &"long_rifle": &"rifle_zip",
	&"peashooter_smg": &"pepper_corkscrew", &"pug_pistol": &"pug_bounce"}
## role id -> the accent of its tool (grapnel, spyglass, stew pot and ladle, sandbags)
const TOOL_GAGS := {&"boarder": &"grapnel_twang", &"lookout": &"spyglass_pop", &"cook": &"ladle_bell", &"sapper": &"sandbag_whump"}
## The arc of each gag: `up` the apex over the launch point and `far` the way along the hit direction (m), `spin` the
## tumble (rad/s); `skid` a flat blow-back first (m), `hop` one bounce first (m along), `wobble` a corkscrew (m)
const SHAPES := {
	&"plain_arc": {"up": 22.0, "far": 9.0, "spin": 16.0},
	&"blunderbuss_blowback": {"up": 20.0, "far": 14.0, "spin": 22.0, "skid": 4.5},
	&"keg_skyhigh": {"up": 32.0, "far": 3.0, "spin": 26.0, "trail": 0.85},
	&"rifle_zip": {"up": 19.0, "far": 18.0, "spin": 5.0},
	&"pepper_corkscrew": {"up": 22.0, "far": 9.0, "spin": 34.0, "wobble": 2.0},
	&"pug_bounce": {"up": 20.0, "far": 10.0, "spin": 16.0, "hop": 3.5},
}
## The flight, then the star: the whole gag is over GAG_S after the launch (F3: no gag covers the fight longer)
const FLIGHT_S: float = 0.7
## The first SLOW_S of the flight eases in (main's reviewed note, 2026-11-25: at 10 m the body left the frame after one
## frame). Only the speed along the path changes: the path, the apex and FLIGHT_S stay. See warp().
const SLOW_S: float = 0.1
## The star (main's LOOK NOTE 2, 2026-11-25: on screen 0.3 s or more): it opens STAR_LEAD_S before the apex, where the
## body has slowed to a speck, and lives STAR_S: a STAR_POP_S pop-in a little past full size, a hold, a STAR_FADE_S fade.
## The gag is still over GAG_S (under a second) after the launch.
const STAR_LEAD_S: float = 0.14
const STAR_S: float = 0.42
const STAR_POP_S: float = 0.07
const STAR_FADE_S: float = 0.1
const GAG_S: float = FLIGHT_S - STAR_LEAD_S + STAR_S
## Where the star is drawn: a viewer-side effect, so it is placed where the viewer sees it, not at the body's true sky
## point (20-32 m up: above a 40 m view, or behind the HUD's top band). Each frame its true point is projected through
## the current camera and the screen point is clamped into the sky strip between the HUD's top band and the aim point
## (the view's middle), STAR_MARGIN (share of the view's height) clear of both and of the side edges; on the lens's
## far side it goes to the edge on the body's side. Its radius on screen is its true one clamped to STAR_SCREEN (shares
## of the view's height), and it is drawn STAR_PLACE_M from the lens at that size (near: at 8 m a lamp post in the street hid it, 2026-11-25). The sim,
## the server and the replay never read this: only _draw() and drawn() do.
const STAR_SCREEN: Vector2 = Vector2(0.07, 0.12)
const STAR_MARGIN: float = 0.03
const STAR_PLACE_M: float = 4.0
const STAR_TIP: float = 0.92 # the shader's star tips reach this share of the quad's radius
## The HUD's top band ends at the lowest edge of its shown controls that start in the top HUD_TOP_SHARE of the view
## (banner, objective line, minimap, kill feed), read every HUD_READ_S while a star is up; HUD_BAND_SHARE with no HUD
const HUD_TOP_SHARE: float = 0.25
const HUD_BAND_SHARE: float = 0.21
const HUD_READ_S: float = 0.5
## The share of the flight a skid or a hop takes, and how high they go (m)
const LEAD_SHARE: float = 0.24
## The rise is 1 - (1 - v)^RISE: the body leaves fast and hangs at its apex (3: the path bows 13 % of its chord or more
## for every gag that goes away; the rising half of a parabola, 2, bows 9-12 %)
const RISE: float = 3.0
const SKID_UP: float = 0.4
const HOP_UP: float = 1.6
## The body is drawn this much larger at the launch (it reads at 40 m) and this small where it becomes the star
const BODY_SCALE: Vector2 = Vector2(1.4, 0.3)
## The stand-in is this tall at scale 1 (a unit's height), and a check's disc for it has this radius
const BODY_M: float = 1.8
const BODY_DISC_M: float = 0.55
## Blobs and stars past FAR_REF_M from the lens grow with their distance, FAR_GAIN_MAX times at most (see "Size")
const FAR_REF_M: float = 14.0
const FAR_GAIN_MAX: float = 4.5
## ... and nearer than FAR_REF_M it is drawn smaller, down to this share (the dust of a kill at arm's length is no wall)
const NEAR_GAIN_MIN: float = 0.8
## The trail: a blob this often (per device class), growing between these radii (m) while it fades over TRAIL_LIFE_S
const TRAIL_HZ: Array[float] = [30.0, 20.0, 20.0, 20.0]
const TRAIL_RADIUS: Vector2 = Vector2(0.75, 1.4)
const TRAIL_LIFE_S: float = 0.27 # 0.3 left a trail blob on the aim point 0.52 s after the launch at 40 m (main: 0.5 s)
## A trail blob is laid where the body was this long ago: the opaque atlas puff must not sit on the body it trails
const TRAIL_LAG_S: float = 0.06
const KICK_RADIUS: Vector2 = Vector2(0.75, 1.9)
const KICK_LIFE_S: float = 0.3
const STAR_RADIUS: float = 3.4
## Bodies in the air at once, and quads, per device class (a kill past it restarts the oldest flight)
const MAX_FLIGHTS: Array[int] = [12, 10, 10, 10]
## Full bodies in the air at once (2026-11-25: the Cove's spawn views draw 887k of the 900k primitives, a body is
## 12,000 triangles). A kill beyond it flies its trail and its star with no body, or takes the oldest body's node
## once that body is in the last quarter of its flight (small, at its apex, a moment before it is the star).
const BODY_POOL: int = 3
const BODY_TAKE_U: float = 0.75
const FX_CAP: Array[int] = [160, 96, 96, 96]
## A kill this near a keg burst, this many physics frames around it, is the keg's
const KEG_REACH_M: float = GagKeg.REACH_M
const KEG_FRAMES: int = GagKeg.FRAMES
const LOG_MAX: int = 256
## Lane gags (brief item 3, the close kill reads): a kill this near the lens (flat metres, the viewer is the killer or
## stands by it) flies the body AT the lens instead of away: it swings past the viewer's shoulder on LENS_SIDE_M to the
## side of the lens, LENS_BACK_M behind it, so at 5 m the gag fills 30 % of the screen or more for a moment while the
## aim point is clear again within 0.5 s (tests/suites/gags_tools.gd). Past it the arc goes away as before (10 m: F3).
const LENS_NEAR_M: float = 7.0
const LENS_SIDE_M: float = 1.1
const LENS_BACK_M: float = 0.6
const LENS_LIFT_M: float = 1.6
## A close kill's body swells toward the lens to this many times its size (the "splat on the glass" read)
const LENS_GROW: float = 1.7
## The sounds (tools/make_gag_sounds.py): gag_<id>.ogg (Vorbis mono; .wav only where that is smaller). The bus, and the short duck of the world under a gag near the
## listener: the gag is the loudest non-voice sound for DUCK_S (rubric B3)
const SOUND_DIR := "res://assets/audio/gags/"
const BUS: StringName = &"Gags"
const DUCKED_BUS: StringName = &"World"
const DUCK_NAME := "GagDuck"
const DUCK_DB: float = -10.0
const DUCK_S: float = 0.5
const DUCK_RELEASE_S: float = 0.15
## A gag is heard at full level this near (rubric B1's 40 m) and never past SOUND_REACH_M
const SOUND_NEAR_M: float = 40.0
const SOUND_REACH_M: float = 120.0
const SOUND_POOL: Array[int] = [6, 4, 4, 4]
const DUST := Color("e6dcc6") # kit.PALETTE bone (SentPacking.STARCH)
## The star's ink rim (shaders/kill_gag.gdshader `ink`, `rim_px`): the outline colour of the starch puff in VfxSheets'
## atlas (the darkest twentieth of its opaque pixels), 2 px at 720p (main's reviewed note on the star, 2026-11-25)
const INK := Color("152931")
const INK_RIM_PX: float = 2.0
## VfxSheets.ATLAS_PATH, its starch_puff row and size (a copy: this class must not load VfxSheets, see GagKeg)
const ATLAS_PATH := "res://assets/vfx/vfx_atlas.png"
const PUFF_ROW: int = 1
const ATLAS_GRID := Vector2i(8, 6)
## How far a trail blob leans to the team's coat (SentPacking.HELMET / BANDANA): the 40 m read of whose body flew
const TRAIL_TEAM: float = 0.55
## The flying body's rim in the team's coat (the toon shader's fresnel rim; no second draw): amount and power
const BODY_RIM := Vector2(1.0, 1.6)
const BOOT := Color("2a2622")

## The suites' switch: off, no kill makes a gag (same seed, same match either way)
static var enabled: bool = true
static var _streams: Dictionary = {}

var gag_log: Array = []
## While a killcam plays, a kill in the live match is logged but not flown or heard (the killcam flies its own)
var quiet: bool = false
## Flights in the air: {id, gag, team, origin, dir, side, t, pos, scale, next_trail, slot, fit, mesh}
var flights: Array[Dictionary] = []
var launched: int = 0
var sounds_played: int = 0
var last_update_us: int = 0

var _fx: Array[Dictionary] = [] # {pos, r0, r1, t, life, shape, alpha}
var _body_nodes: Array[MeshInstance3D] = []
var _body_material: StandardMaterial3D = null
var _last: Dictionary = {} # victim instance id -> {gag, accent, dir} of its last kill (the killcam flies it again)
var _eye := Vector3.INF
## The lens the gag is sized for when it is not the viewport's camera (lane clip: the share card's camera while it takes
## its picture); null: the viewport's camera
var eye_camera: Camera3D = null
var _fx_mm: MultiMesh = null
var _players: Array[AudioStreamPlayer3D] = []
var _next_player: int = 0
var _time: float = 0.0
var _duck_until: float = -1.0
var _played_at: Dictionary = {} # sound player -> this node's _time when its gag sound started (game time)
var _rng := RandomNumberGenerator.new()
var _band: float = -1.0 # the HUD's top band (px), read at _band_at
var _band_at: float = -INF
## Lane gags: the role tools' punchline words (scripts/gags/tool_words.gd), one Label a word made at the start
var words: ToolWords = null

static func make() -> KillGags:
	var node := KillGags.new()
	node.name = "KillGags"
	return node

# ---- the ids (pure) ----------------------------------------------------------------------------------

static func gag_for(weapon_id: StringName, keg: bool = false) -> StringName:
	return KEG if keg else WEAPON_GAGS.get(weapon_id, PLAIN)

static func accent_for(role_id: StringName) -> StringName:
	return TOOL_GAGS.get(role_id, &"")

static func weapon_id_of(unit: Node) -> StringName:
	var weapon = unit.get("current_weapon") if unit and is_instance_valid(unit) else null
	var stats: Resource = weapon.get("stats") if weapon else null
	if stats == null:
		return &""
	# a role's weapon is a copy of its file (RoleBody.arm), so the copy has no path: the weapon remembers the file
	var path: String = stats.resource_path if stats.resource_path != "" else str(weapon.get_meta(RoleBody.META_WORN, ""))
	return StringName(path.get_file().get_basename())

static func role_id_of(unit: Node) -> StringName:
	var def := Roles.of(unit) if unit and is_instance_valid(unit) else null
	return def.id if def else &""

## VfxSheets.on_keg: a keg burst here, now (kept in GagKeg, a file with no other class: see its header)
static func note_keg(at: Vector3) -> void:
	GagKeg.note(at)

static func keg_near(at: Vector3, frame: int) -> bool:
	return GagKeg.near(at, frame)

## Where the body is `u` (0-1) into its flight: x along the hit direction, y up, z to the side (m)
## The share of the path a flight has covered at time share `u`: a quadratic ease-in over the first SLOW_S, then a
## straight run whose speed matches the ease's at the seam (w(a) = a / (2 - a), w(1) = 1)
static func warp(u: float) -> float:
	var a := SLOW_S / FLIGHT_S
	var b := a / (2.0 - a)
	var v := clampf(u, 0.0, 1.0)
	if v < a:
		return b * (v / a) * (v / a)
	return b + (1.0 - b) * (v - a) / (1.0 - a)

static func path_at(gag: StringName, u: float) -> Vector3:
	var s: Dictionary = SHAPES.get(gag, SHAPES[PLAIN])
	var lead := float(s.get("skid", s.get("hop", 0.0)))
	var along := 0.0
	var base := 0.0
	var v := clampf(u, 0.0, 1.0)
	if lead > 0.0:
		var k := minf(v / LEAD_SHARE, 1.0)
		along = lead * k
		base = HOP_UP * sin(k * PI) if s.has("hop") else SKID_UP * k
		v = maxf(0.0, (v - LEAD_SHARE) / (1.0 - LEAD_SHARE))
	along += (float(s.far) - lead) * v
	var up := base + (float(s.up) - base) * (1.0 - pow(1.0 - v, RISE)) # it slows into the apex
	return Vector3(along, up, float(s.get("wobble", 0.0)) * sin(u * TAU * 3.0) * (1.0 - u))

# ---- a kill ------------------------------------------------------------------------------------------

func _ready() -> void:
	add_to_group(GROUP)
	_rng.seed = 20261125
	words = ToolWords.make()
	add_child(words)
	_body_material = StandardMaterial3D.new() # the fallback figure's (a unit with no skinned body)
	_body_material.vertex_color_use_as_albedo = true
	_body_material.vertex_color_is_srgb = true
	_body_material.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	_body_material.roughness = 1.0
	for i in BODY_POOL:
		var body := MeshInstance3D.new()
		body.name = "Body%d" % i
		body.visible = false
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(body)
		_body_nodes.append(body)
	_fx_mm = MultiMesh.new()
	_fx_mm.transform_format = MultiMesh.TRANSFORM_3D
	_fx_mm.use_colors = true
	_fx_mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0) # an instance's scale is its radius
	_fx_mm.mesh = quad
	_fx_mm.instance_count = FX_CAP.max()
	_fx_mm.visible_instance_count = 0
	var fx_material := ShaderMaterial.new()
	fx_material.shader = load("res://shaders/kill_gag.gdshader")
	if ResourceLoader.exists(ATLAS_PATH): # the outlined toon puff SentPacking's puffs wear (VfxSheets' starch_puff row)
		fx_material.set_shader_parameter("atlas", load(ATLAS_PATH))
		fx_material.set_shader_parameter("use_atlas", true)
	fx_material.set_shader_parameter("ink", INK)
	fx_material.set_shader_parameter("rim_px", INK_RIM_PX)
	_holder("Fx", _fx_mm, fx_material)
	for i in SOUND_POOL[DeviceClass.current]:
		var p := AudioStreamPlayer3D.new()
		p.name = "Sound%d" % i
		p.bus = _ensure_bus()
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.unit_size = SOUND_NEAR_M
		p.max_distance = SOUND_REACH_M
		add_child(p)
		_players.append(p)

func _holder(node_name: String, mm: MultiMesh, material: Material) -> void:
	var holder := MultiMeshInstance3D.new()
	holder.name = node_name
	holder.multimesh = mm
	holder.material_override = material
	holder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.custom_aabb = AABB(Vector3(-300, -20, -300), Vector3(600, 140, 600)) # it moves: never culled by a stale box
	add_child(holder)

## SentPacking, as it takes a body in its puff: the gag for this kill. `from` is where the killer stood at the beat
## (INF: unknown), `frame` the beat's physics frame, `weapon` and `role` what the killer held and was at the beat.
## Returns the flight's id (-1: no flight).
func on_packed(victim: Node, killer: Node, at: Vector3, from: Vector3, frame: int, match_time: float = 0.0,
		weapon: StringName = &"", role: StringName = &"") -> int:
	if not enabled:
		return -1
	var team := int(victim.get("team")) if victim else 0
	var gag := gag_for(weapon if weapon != &"" else weapon_id_of(killer), keg_near(at, frame))
	var accent := accent_for(role if role != &"" else role_id_of(killer))
	var dir := Vector3(at.x - from.x, 0.0, at.z - from.z) if from.is_finite() else Vector3.ZERO
	if dir.length() < 0.05: # no killer, or on top of it: any way, from this node's own generator
		dir = Vector3.FORWARD.rotated(Vector3.UP, _rng.randf() * TAU)
	gag_log.append([match_time, _name_of(victim), _name_of(killer), gag, accent, team])
	if gag_log.size() > LOG_MAX:
		gag_log.pop_front()
	gag_played.emit(victim, killer, gag, accent)
	if victim:
		_last[victim.get_instance_id()] = {"gag": gag, "accent": accent, "dir": dir.normalized()}
	if quiet:
		return -1
	play_sound(gag, accent, at)
	if words and accent != &"":
		words.show_word(accent, at)
	return launch(at, dir.normalized(), team, gag, victim, lens_target(at))

## The gag of this unit's last kill: {gag, accent, dir}, empty when it has none
func last_for(victim: Node) -> Dictionary:
	return _last.get(victim.get_instance_id(), {}) if victim and is_instance_valid(victim) else {}

## What the killcam's tail needs of this unit's last kill (it reaches this node by its group, not its class: no load
## path from the killcam to here): {gag, accent, dir, seconds, up, far}; empty when the kill had no gag or flies none
func tail_for(victim: Node) -> Dictionary:
	var last := last_for(victim)
	if last.is_empty() or not enabled or AccessSettings.reduced_motion:
		return {}
	var shape: Dictionary = SHAPES.get(last.gag, SHAPES[PLAIN])
	return {"gag": last.gag, "accent": last.accent, "dir": last.dir, "seconds": GAG_S, "up": float(shape.up), "far": float(shape.far)}

## The killcam's own flight of a kill that is already in the log: flown and heard again, not logged again
func replay_gag(at: Vector3, dir: Vector3, team: int, gag: StringName, accent: StringName, model: Node) -> int:
	if not enabled:
		return -1
	play_sound(gag, accent, at)
	if words and accent != &"":
		words.show_word(accent, at)
	return launch(at, dir, team, gag, model)

## Takes every flight, blob and star out of the air (the killcam starts: the live match's gags are not its picture)
func clear() -> void:
	flights.clear()
	_fx.clear()
	_draw()

static func _name_of(unit: Node) -> String:
	return str(unit.get("character_name")) if unit and is_instance_valid(unit) else ""

## A body leaves `at` along `dir` (flat, unit length) on the gag's arc, looking like `model` (a unit; null: a plain
## figure in the team's coat).
## Where a close kill's body flies (beside and just behind the lens, on the side of the screen the victim is on), or
## INF: the kill is not close to the lens (or no lens), so the body takes its arc away
func lens_target(at: Vector3) -> Vector3:
	var cam := eye_camera if is_instance_valid(eye_camera) else (get_viewport().get_camera_3d() if is_inside_tree() else null)
	if cam == null or Vector2(cam.global_position.x - at.x, cam.global_position.z - at.z).length() > LENS_NEAR_M:
		return Vector3.INF
	var b := cam.global_transform.basis
	var right := b.x.normalized()
	var side := 1.0 if right.dot(at - cam.global_position) >= 0.0 else -1.0
	return cam.global_position + right * side * LENS_SIDE_M + b.z.normalized() * LENS_BACK_M

## A body leaves `at` along `dir` (flat, unit length) on the gag's arc, looking like `model` (a unit; null: a plain
## figure in the team's coat). `lens` (not INF): it flies at the lens to that point instead (lens_target).
func launch(at: Vector3, dir: Vector3, team: int, gag: StringName, model: Node = null, lens: Vector3 = Vector3.INF) -> int:
	launched += 1
	if AccessSettings.reduced_motion:
		return -1
	var cap: int = MAX_FLIGHTS[DeviceClass.current]
	while flights.size() >= cap:
		flights.pop_front()
	var look := look_of(model)
	if look.is_empty():
		look = {"mesh": body_mesh(clampi(team, 0, 1)), "fit": Transform3D.IDENTITY, "material": _body_material}
	var slot := _body_slot()
	if slot >= 0:
		var body := _body_nodes[slot]
		body.mesh = look.mesh
		body.set_surface_override_material(0, rimmed(look.material, clampi(team, 0, 1)))
	flights.append({"id": launched, "gag": gag, "team": clampi(team, 0, 1), "origin": at, "dir": dir,
		"side": dir.cross(Vector3.UP).normalized(), "t": 0.0, "pos": at, "scale": BODY_SCALE.x, "next_trail": 0.0,
		"slot": slot, "fit": look.fit, "mesh": look.mesh})
	if lens.is_finite():
		flights[-1]["lens"] = lens
	_add_fx(at + Vector3.UP * 0.4, KICK_RADIUS, KICK_LIFE_S, 0, 0.9, DUST)
	_draw()
	return launched

## A free body node, or the oldest body's once it is nearly the star; -1: this flight has no body (BODY_POOL)
func _body_slot() -> int:
	var used := {}
	var oldest: Dictionary = {}
	for f in flights: # in launch order
		if int(f.slot) >= 0:
			used[int(f.slot)] = true
			if oldest.is_empty():
				oldest = f
	for i in BODY_POOL:
		if not used.has(i):
			return i
	if not oldest.is_empty() and float(oldest.t) / FLIGHT_S >= BODY_TAKE_U:
		var taken := int(oldest.slot)
		oldest.slot = -1
		return taken
	return -1

## Where the flying body with this id is now (INF once it is the star)
func body_position(id: int) -> Vector3:
	for f in flights:
		if int(f.id) == id:
			return f.pos
	return Vector3.INF

func _add_fx(pos: Vector3, radius: Vector2, life: float, shape: int, alpha: float, tint: Color) -> void:
	while _fx.size() >= FX_CAP[DeviceClass.current]:
		_fx.pop_front()
	_fx.append({"pos": pos, "r0": radius.x, "r1": radius.y, "t": 0.0, "life": life, "shape": shape, "alpha": alpha,
		"roll": _rng.randf() * TAU, "tint": tint, "cell": _rng.randi_range(0, ATLAS_GRID.x - 1)})

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_time += delta
	_duck()
	if flights.is_empty() and _fx.is_empty():
		last_update_us = Time.get_ticks_usec() - t0
		return
	var step := 1.0 / TRAIL_HZ[DeviceClass.current]
	var keep: Array[Dictionary] = []
	for f in flights:
		f.t += delta
		var u := float(f.t) / FLIGHT_S
		if not f.get("starred", false) and float(f.t) >= FLIGHT_S - STAR_LEAD_S: # the body, a speck at its apex, pings
			f.starred = true
			_add_fx(_world(f, 1.0), Vector2(STAR_RADIUS, STAR_RADIUS), STAR_S, 1, 1.0, DUST)
		if u >= 1.0: # the apex: the star has it
			continue
		f.pos = _world(f, u)
		f.scale = BODY_SCALE.x * lerpf(1.0, LENS_GROW, u * u) if f.has("lens") else lerpf(BODY_SCALE.x, BODY_SCALE.y, pow(u, 1.5))
		while float(f.next_trail) <= float(f.t) - TRAIL_LAG_S:
			_add_fx(_world(f, float(f.next_trail) / FLIGHT_S), TRAIL_RADIUS * (lerpf(1.0, 0.55, u) * float(SHAPES[f.gag].get("trail", 1.0))), TRAIL_LIFE_S, 0, 0.8, DUST.lerp(coat(int(f.team)), TRAIL_TEAM))
			f.next_trail += step
		keep.append(f)
	flights = keep
	var live: Array[Dictionary] = []
	for x in _fx:
		x.t += delta
		if float(x.t) < float(x.life):
			live.append(x)
	_fx = live
	_draw()
	last_update_us = Time.get_ticks_usec() - t0

func _world(f: Dictionary, u: float) -> Vector3:
	if f.has("lens"): # a close kill: a bow from the victim's chest, up and over, to beside the lens
		var w := warp(u)
		var p0 := (f.origin as Vector3) + Vector3.UP * 0.9
		var p2: Vector3 = f.lens
		var p1 := (p0 + p2) * 0.5 + Vector3.UP * LENS_LIFT_M
		return p0.lerp(p1, w).lerp(p1.lerp(p2, w), w)
	var p := path_at(f.gag, warp(u))
	return (f.origin as Vector3) + (f.dir as Vector3) * p.x + Vector3.UP * p.y + (f.side as Vector3) * p.z

## A quad's radius and opacity now: a blob grows and fades; the star snaps open, twinkles and closes
static func fx_now(x: Dictionary) -> Vector2:
	var k := clampf(float(x.t) / float(x.life), 0.0, 1.0)
	if int(x.shape) == 1:
		var pop := minf(float(x.t) / STAR_POP_S, 1.0)
		var fade := smoothstep(float(x.life) - STAR_FADE_S, float(x.life), float(x.t))
		return Vector2(float(x.r1) * sin(pop * PI * 0.5) * (1.0 + 0.15 * sin(pop * PI)) * (1.0 - 0.3 * fade), float(x.alpha) * (1.0 - fade))
	return Vector2(lerpf(float(x.r0), float(x.r1), sqrt(k)), float(x.alpha) * (1.0 - k * k))

## Draws the gag now for `cam` (null: the viewport's camera again)
func draw_for(cam: Camera3D) -> void:
	eye_camera = cam
	if words:
		words.eye_camera = cam
	_draw()

func _draw() -> void:
	var camera := eye_camera if is_instance_valid(eye_camera) else (get_viewport().get_camera_3d() if is_inside_tree() else null)
	_eye = camera.global_position if camera else Vector3.INF
	var flying := {}
	for f in flights:
		if int(f.slot) < 0:
			continue
		var turn := Basis(f.side as Vector3, -float(f.t) * float(SHAPES[f.gag].spin)) * Basis.looking_at(f.side as Vector3, Vector3.UP)
		var body := _body_nodes[int(f.slot)]
		body.global_transform = Transform3D(turn.scaled(Vector3.ONE * float(f.scale) * body_gain(f.pos)), f.pos) * (f.fit as Transform3D)
		body.visible = true
		flying[int(f.slot)] = true
	for i in _body_nodes.size():
		if _body_nodes[i].visible and not flying.has(i):
			_body_nodes[i].visible = false
			_body_nodes[i].mesh = null
	var n := 0
	for x in _fx:
		var now := fx_now(x)
		var at: Vector3 = x.pos
		var size := now.x * far_gain(x.pos)
		if int(x.shape) == 1:
			x.erase("seen")
			if camera:
				x.seen = star_seen(camera, x.pos, float(x.r1))
				at = x.seen[0]
				size = now.x / float(x.r1) * float(x.seen[1])
		_fx_mm.set_instance_transform(n, Transform3D(Basis.from_scale(Vector3.ONE * maxf(size, 0.001)), at))
		var tint: Color = x.tint
		_fx_mm.set_instance_color(n, Color(tint.r, tint.g, tint.b, now.y))
		_fx_mm.set_instance_custom_data(n, Color(float(x.shape), float(x.roll) + (float(x.t) * 5.0 if int(x.shape) == 1 else 0.0), float(x.cell), 0.0))
		n += 1
	_fx_mm.visible_instance_count = n

## Everything the gag draws this frame, for a check that projects it through a camera: [place, radius (m), shape
## (0 blob, 1 star, 2 body), opacity]
func drawn() -> Array:
	var out: Array = []
	for f in flights:
		if int(f.slot) >= 0:
			out.append([f.pos, BODY_DISC_M * float(f.scale) * body_gain(f.pos), 2, 1.0])
	for x in _fx:
		var now := fx_now(x)
		if x.has("seen"):
			out.append([x.seen[0], now.x / float(x.r1) * float(x.seen[1]), int(x.shape), now.y])
		else:
			out.append([x.pos, now.x * far_gain(x.pos), int(x.shape), now.y])
	return out

## Where the viewer sees a star whose true point is `pos` (radius `r1` at full size): [place, full radius] (see
## STAR_SCREEN). Viewer-side only.
func star_seen(cam: Camera3D, pos: Vector3, r1: float) -> Array:
	var view := get_viewport().get_visible_rect().size
	var half := tan(deg_to_rad(cam.fov) * 0.5)
	var local := cam.global_transform.affine_inverse() * pos
	var c := view * 0.5 + Vector2(local.x, -local.y).normalized() * view.length() # past the lens: its side's edge
	var px := 0.0
	if -local.z > cam.near:
		c = cam.unproject_position(pos)
		px = r1 * far_gain(pos) / (-local.z * half) * view.y * 0.5
	var m := STAR_MARGIN * view.y
	var top := _hud_band(view) + m
	var bottom := view.y * 0.5 - m # the aim point stays clear
	px = minf(clampf(px, STAR_SCREEN.x * view.y, STAR_SCREEN.y * view.y), maxf(bottom - top, 0.0) * 0.5 / (STAR_TIP * 1.15))
	var tip := px * STAR_TIP * 1.15 # the pop's overshoot
	c.x = clampf(c.x, tip + m, view.x - tip - m)
	c.y = clampf(c.y, top + tip, maxf(top + tip, bottom - tip))
	return [cam.project_position(c, STAR_PLACE_M), px / (view.y * 0.5) * STAR_PLACE_M * half]

## The lowest edge (px) of the HUD's shown controls in its top band (see HUD_TOP_SHARE), read every HUD_READ_S
func _hud_band(view: Vector2) -> float:
	if _band >= 0.0 and _time - _band_at < HUD_READ_S:
		return _band
	_band_at = _time
	_band = HUD_BAND_SHARE * view.y
	var scene := get_tree().current_scene if is_inside_tree() else null
	var hud := scene.get_node_or_null("HUD") as CanvasLayer if scene else null
	if hud and hud.visible:
		var band := 0.0
		for node in hud.find_children("*", "Control", true, false):
			var c := node as Control
			var r := c.get_global_rect()
			if c.is_visible_in_tree() and not (c is BoxContainer) and r.position.y < HUD_TOP_SHARE * view.y and r.get_area() < 0.25 * view.x * view.y:
				band = maxf(band, r.end.y)
		if band > 0.0:
			_band = band
	return _band

## How much larger a blob or a star at `pos` is drawn for the lens of the last drawn frame (see "Size")
func far_gain(pos: Vector3) -> float:
	return clampf(_eye.distance_to(pos) / FAR_REF_M, NEAR_GAIN_MIN, FAR_GAIN_MAX) if _eye.is_finite() else 1.0

## How much larger the flying body is drawn far off (never smaller near): the root of the blobs' gain, so a 40 m body
## reads as a body beside its trail and not as a 30 px speck inside it (main's reviewed note, 2026-11-25)
func body_gain(pos: Vector3) -> float:
	return maxf(1.0, sqrt(far_gain(pos)))

## What the gags cost this frame (the suite's budgets)
func frame_cost() -> Dictionary:
	var draw := 0
	var body_tris := 0
	var bodies := 0
	for body in _body_nodes:
		if body.visible and body.mesh:
			bodies += 1
			draw += body.mesh.get_surface_count()
			body_tris += triangles_of(body.mesh)
	var quads := _fx_mm.visible_instance_count
	return {"draw": draw + (1 if quads > 0 else 0), "transparent": 1 if quads > 0 else 0, "particles": 0, "quads": quads,
		"bodies": bodies, "flights": flights.size(), "triangles": body_tris + quads * 2, "body_triangles": body_tris, "update_us": last_update_us}

# ---- the sound ---------------------------------------------------------------------------------------

## The sound of a gag or an accent id; null for &"" (a killer with no accent) and for an id with no file. Cached.
## &"" never becomes a key: in Godot 4.3 a Dictionary takes the write `d[&""] = x` (the key shows in keys()), but
## `has(&"")` stays false and `d[&""]` raises "Invalid access ... 'StringName' on ... 'Dictionary'" - the replay
## suite's 10 script errors (2026-11-25: every kill by a unit with no role accent asked for its accent's sound).
static func stream_for(id: StringName) -> AudioStream:
	if id == &"":
		return null
	if not _streams.has(id):
		var stream: AudioStream = null
		for ext: String in ["ogg", "wav"]: # the generator keeps the smaller of the two per sound
			var path := "%sgag_%s.%s" % [SOUND_DIR, id, ext]
			if stream == null and ResourceLoader.exists(path):
				stream = load(path) as AudioStream
		_streams[id] = stream
	return _streams[id]

static func _ensure_bus() -> StringName:
	if AudioServer.get_bus_index(BUS) < 0:
		AudioServer.add_bus()
		var index := AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, BUS)
		AudioServer.set_bus_send(index, &"Master")
	return BUS

## The players whose gag sound is still within its length in game time. The mixer runs in wall time: a check that
## runs the sim faster or slower than the wall (--fixed-fps under load) asks this, not `playing`.
func sounding() -> Array:
	var out: Array = []
	for p: AudioStreamPlayer3D in _players:
		if _played_at.has(p) and p.stream and _time - float(_played_at[p]) < p.stream.get_length():
			out.append(p)
	return out

## The players of the pool (the mix check reads them)
func sound_players() -> Array:
	var out: Array = [] # untyped on purpose: the caller asks it about players of any class
	out.assign(_players)
	return out

## The gag's sound, and the accent's a beat later, where the body was. Near the listener the world ducks under it.
func play_sound(gag: StringName, accent: StringName, at: Vector3) -> void:
	var heard := false
	for id: StringName in [gag, accent]:
		var stream := stream_for(id)
		if stream == null or _players.is_empty():
			continue
		var p := _players[_next_player % _players.size()]
		_next_player += 1
		p.stream = stream
		p.global_position = at + Vector3.UP * 1.5
		p.play()
		_played_at[p] = _time
		sounds_played += 1
		heard = true
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if heard and camera and camera.global_position.distance_to(at) <= SOUND_REACH_M * 0.5:
		_duck_until = _time + DUCK_S

func _duck_effect(create: bool) -> AudioEffectAmplify:
	var bus := AudioServer.get_bus_index(DUCKED_BUS)
	if bus < 0:
		return null
	for i in AudioServer.get_bus_effect_count(bus):
		var fx := AudioServer.get_bus_effect(bus, i)
		if fx is AudioEffectAmplify and fx.resource_name == DUCK_NAME:
			return fx
	if not create:
		return null
	var amp := AudioEffectAmplify.new()
	amp.resource_name = DUCK_NAME
	AudioServer.add_bus_effect(bus, amp)
	return amp

func _duck() -> void:
	if _duck_until < 0.0:
		return
	var amp := _duck_effect(true)
	if amp == null:
		_duck_until = -1.0
		return
	var left := _duck_until - _time
	amp.volume_db = DUCK_DB if left > 0.0 else DUCK_DB * clampf(1.0 + left / DUCK_RELEASE_S, 0.0, 1.0)
	if left <= -DUCK_RELEASE_S:
		amp.volume_db = 0.0
		_duck_until = -1.0

func _exit_tree() -> void:
	var amp := _duck_effect(false)
	if amp:
		amp.volume_db = 0.0 # a match that ends mid-gag leaves the world at its own level

# ---- the body ----------------------------------------------------------------------------------------

static var _bodies: Dictionary = {}
static var _looks: Dictionary = {} # Mesh -> the transform that stands its bind pose BODY_M tall round its middle
static var _tris: Dictionary = {}
static var _rims: Dictionary = {} # "<material id>|<team>" -> [weakref(source), its copy with the team rim]

static func coat(team: int) -> Color:
	return SentPacking.HELMET if team == 0 else SentPacking.BANDANA

## The body's own toon material with a rim in the team's coat (a copy, cached; the live units keep theirs). A material
## that is not the toon shader (the fallback figure's) is returned as it is: its vertex colours are the coat already.
static func rimmed(material: Material, team: int) -> Material:
	var shader := material as ShaderMaterial
	if shader == null:
		return material
	var key := "%d|%d" % [shader.get_instance_id(), team]
	if not _rims.has(key):
		# the own unit's materials are per-match copies (OwnView): a key whose source is gone is dropped on a miss
		# (feature leaks, 2026-11-25: one more entry every match before)
		for k: String in _rims.keys():
			if (_rims[k][0] as WeakRef).get_ref() == null:
				_rims.erase(k)
		var copy := shader.duplicate() as ShaderMaterial
		var c := coat(team)
		copy.set_shader_parameter("rim_color", Color(c.r * 2.2, c.g * 2.2, c.b * 2.2))
		copy.set_shader_parameter("rim_amount", BODY_RIM.x)
		copy.set_shader_parameter("rim_power", BODY_RIM.y)
		_rims[key] = [weakref(shader), copy]
	return _rims[key][1]

## A mesh's triangles (a check's count: it reads the mesh back, so never on a kill's path)
static func triangles_of(mesh: Mesh) -> int:
	if not _tris.has(mesh):
		var n := 0
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			var index = arrays[Mesh.ARRAY_INDEX]
			n += (index.size() if index != null and index.size() > 0 else (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		_tris[mesh] = n
	return _tris[mesh]

## What a unit's stand-in is made of: {mesh, fit, material}: its own skinned body mesh (the role's body, RoleLook)
## drawn unskinned, so in its bind pose with the limbs wide, and the toon material the unit wears. Empty for a unit
## with no skinned body. It reads the skeleton's REST once a mesh, never a pose, and only here (no match server runs it).
static func look_of(unit: Node) -> Dictionary:
	var visual := unit.get_node_or_null("CharacterModel") as CharacterVisual if unit and is_instance_valid(unit) else null
	var mi := RoleLook.body_of(visual) if visual and visual.model else null
	if mi == null or mi.mesh == null:
		return {}
	var mesh := mi.mesh
	if not _looks.has(mesh):
		var fit := Transform3D.IDENTITY
		var skeleton := mi.get_node_or_null(mi.skeleton) as Skeleton3D
		if skeleton and mi.skin and mi.skin.get_bind_count() > 0:
			var bone := mi.skin.get_bind_bone(0)
			if bone < 0:
				bone = skeleton.find_bone(mi.skin.get_bind_name(0))
			if bone >= 0: # mesh space -> skeleton space in the bind pose: the same for every bone
				fit = skeleton.get_bone_global_rest(bone) * mi.skin.get_bind_pose(0)
		var box := fit * mesh.get_aabb()
		_looks[mesh] = Transform3D(Basis.from_scale(Vector3.ONE * (BODY_M / maxf(box.size.y, 0.01))), Vector3.ZERO) \
			* Transform3D(Basis.IDENTITY, -box.get_center()) * fit
	return {"mesh": mesh, "fit": _looks[mesh], "material": mi.get_surface_override_material(0)}

## A toon figure of primitives, limbs thrown wide, in the team's coat (one surface, vertex colours): the hat is off
## already (SentPacking drops it). Its middle is the hips.
static func body_mesh(team: int) -> ArrayMesh:
	if _bodies.has(team):
		return _bodies[team]
	var coat: Color = SentPacking.HELMET if team == 0 else SentPacking.BANDANA
	var torso := CapsuleMesh.new()
	torso.radius = 0.2
	torso.height = 0.66
	var head := SphereMesh.new()
	head.radius = 0.17
	head.height = 0.34
	var arm := CapsuleMesh.new()
	arm.radius = 0.07
	arm.height = 0.56
	var leg := CapsuleMesh.new()
	leg.radius = 0.09
	leg.height = 0.66
	for m: PrimitiveMesh in [torso, arm, leg]:
		m.set("radial_segments", 8)
		m.set("rings", 2)
	head.radial_segments = 10
	head.rings = 5
	var parts: Array = [[torso, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.18, 0.0)), coat], [head, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.7, 0.0)), DUST]]
	for sx: float in [-1.0, 1.0]:
		parts.append([arm, Transform3D(Basis(Vector3.BACK, -sx * 2.1), Vector3(sx * 0.42, 0.52, 0.0)), coat])
		parts.append([leg, Transform3D(Basis(Vector3.BACK, -sx * 0.5), Vector3(sx * 0.24, -0.42, 0.0)), BOOT])
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for part: Array in parts:
		var arrays: Array = (part[0] as PrimitiveMesh).get_mesh_arrays()
		var xf: Transform3D = part[1]
		var first := verts.size()
		for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			verts.append(xf * v)
			colors.append(part[2])
		for nrm: Vector3 in arrays[Mesh.ARRAY_NORMAL]:
			normals.append(xf.basis * nrm)
		for i: int in arrays[Mesh.ARRAY_INDEX]:
			indices.append(first + i)
	var data: Array = []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = verts
	data[Mesh.ARRAY_NORMAL] = normals
	data[Mesh.ARRAY_COLOR] = colors
	data[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	_bodies[team] = mesh
	return mesh

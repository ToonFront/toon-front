class_name PortraitPuppet
extends Control
# The living portrait on the radio card (lane portrait, showpiece pillar 1, rubric C5): a 2D cut-out puppet made from the
# painted portraits (assets/commanders/<id>.png, cut by assets/commanders/cut_layers.py into a body and a head layer).
# Layers, back to front: the frame, the body (it breathes), the head (it tilts, bobs, shakes and sinks by mood), the
# eyelids (they blink), the brows (set by mood), the mouth (it flaps in time with the gibberish voice and rests when the
# voice ends), the cheeks' flush, and one prop gag per mood (a Gag child, "Gag_<mood>"; PortraitMoods.GAG).
# The mouth follows the voice's own timing (GibberishVoice: every character 1 / SPEAK_CPS s, a run of up to three
# letters one blip, spaces and punctuation pauses), stretched to the line's audio_s so a recorded voice keeps step too.
# Everything is drawn in _draw (no TextureRect, no Sprite2D). Display only: it reads no wall clock, no sim state,
# and its blink timing comes from its own generator seeded by the commander's name, never the match's numbers.

## The shown region of the 287 x 384 painting (cut_layers.py CROP); every rig coordinate below is in its pixels
const CROP_SIZE := Vector2(230.0, 307.0)
const FRAME: float = 3.0
const BLINK_S: float = 0.14
const BLINK_GAP := Vector2(2.2, 4.6)
## The mouth's flap shapes: 0 rest, 1 small, 2 wide, 3 round
const MOUTH_SHAPES: int = 4
const VOWELS_WIDE := "aeiyAEIY"
const VOWELS_ROUND := "ouwOUW"

const RIG := {
	"puddifoot": {
		"body": "res://assets/commanders/puddifoot_body.png", "head": "res://assets/commanders/puddifoot_head.png",
		"head_at": Vector2(25, 4), "pivot": Vector2(120, 170),
		"eyes": [Vector2(106, 97), Vector2(136, 97)], "eye_r": 6.0, "brow_y": 87.0, "brow_len": 12.0, "brow_w": 4.0,
		"brow": Color("f4f1ea"), "brow_ink": Color("6b5a4c"), "skin": Color("e8907a"), "mouth": Vector2(120, 132), "mouth_w": 15.0,
		"mouth_bg": Color("e9a48c"), "cheeks": [Vector2(95, 113), Vector2(147, 113)], "ears": [Vector2(78, 104), Vector2(163, 104)],
		"hat_top": Vector2(120, 14),
		# the mood backdrop (portrait_backdrop.gd): the oval inside the painted ring, the shapes' centre, and the figure
		# outline that is drawn again over the backdrop (the bath, the arms, the trumpet; the head layer is drawn anyway)
		"oval_c": Vector2(115, 158), "oval_r": Vector2(107, 166), "burst_c": Vector2(121, 92),
		"figure": [Vector2(0, 192), Vector2(18, 154), Vector2(24, 108), Vector2(68, 108), Vector2(74, 140),
			Vector2(150, 126), Vector2(198, 116), Vector2(232, 126), Vector2(232, 310), Vector2(0, 310)],
	},
	"rook": {
		"body": "res://assets/commanders/rook_body.png", "head": "res://assets/commanders/rook_head.png",
		"head_at": Vector2(79, 24), "pivot": Vector2(130, 125),
		"eyes": [Vector2(113, 80), Vector2(141, 80)], "eye_r": 5.0, "brow_y": 71.0, "brow_len": 10.0, "brow_w": 3.0,
		"brow": Color("4a2e22"), "brow_ink": Color("2a1810"), "skin": Color("d8957a"), "mouth": Vector2(129, 103), "mouth_w": 13.0,
		"mouth_bg": Color("d48f74"), "cheeks": [Vector2(104, 93), Vector2(151, 93)], "ears": [Vector2(96, 78), Vector2(160, 78)],
		"hat_top": Vector2(128, 28),
		"kettle": Vector2(116, 235), "spout": Vector2(173, 220), "lid": Vector2(111, 195), "spyglass": Vector2(206, 107),
		"oval_c": Vector2(115, 160), "oval_r": Vector2(110, 166), "burst_c": Vector2(128, 76),
		"figure": [Vector2(232, 78), Vector2(232, 205), Vector2(222, 232), Vector2(218, 310), Vector2(8, 310),
			Vector2(8, 200), Vector2(20, 165), Vector2(44, 118), Vector2(88, 106), Vector2(172, 110), Vector2(178, 82)],
	},
}

const INK := Color("2a1a14")
const Backdrop := preload("res://scripts/commander_voice/portrait_backdrop.gd")
const MOUTH_IN := Color("5a1e1a")
const TONGUE := Color("c9555a")

var commander: String = ""
var team: int = 0
var mood: String = PortraitMoods.DEFAULT
var speaking: bool = false
## The mouth shape now (0 rest) and how often it changed while a voice played (the checks read these)
var mouth: int = 0
var mouth_changes: int = 0
var blinks: int = 0
var blinking: bool = false

var _body: Texture2D = null
var _head: Texture2D = null
var _text: String = ""
var _audio_s: float = 0.0
var _t: float = 0.0 # time into the line (voice time)
var _clock: float = 0.0 # puppet time (idle motion)
var _mood_t: float = 0.0 # time since the mood came on (its own head loop and backdrop)
var _blink_left: float = 0.0
var _next_blink: float = 0.0
var _rng := RandomNumberGenerator.new()
var _gags: Dictionary = {} # mood -> Gag
var _squeak: AudioStreamPlayer = null

static var _squeak_stream: AudioStreamWAV = null

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for m: String in PortraitMoods.MOODS:
		var gag := Gag.new()
		gag.name = "Gag_" + m
		gag.mood = m
		gag.puppet = self
		gag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gag.set_anchors_preset(Control.PRESET_FULL_RECT)
		gag.visible = false
		add_child(gag)
		_gags[m] = gag
	_squeak = AudioStreamPlayer.new()
	_squeak.name = "Squeak"
	_squeak.bus = &"UI" if AudioServer.get_bus_index(&"UI") >= 0 else &"Master"
	_squeak.volume_db = -10.0
	_squeak.stream = squeak_stream()
	add_child(_squeak)

## The commander and the line's mood; null textures (a commander with no layers) draw nothing
func show_speaker(who: String, for_team: int, a_mood: String = PortraitMoods.DEFAULT) -> void:
	if who != commander:
		commander = who
		_rng.seed = hash(who)
		_next_blink = _rng.randf_range(BLINK_GAP.x, BLINK_GAP.y)
		var rig: Dictionary = RIG.get(who, {})
		_body = load(rig.body) as Texture2D if not rig.is_empty() else null
		_head = load(rig.head) as Texture2D if not rig.is_empty() else null
	team = for_team
	mood = a_mood if a_mood in PortraitMoods.MOODS else PortraitMoods.DEFAULT
	_mood_t = 0.0
	for m: String in _gags:
		var gag: Gag = _gags[m]
		gag.kind = PortraitMoods.gag_for(who, m)
		gag.visible = m == mood and gag.kind != ""
		gag.restart()
	queue_redraw()

func has_rig() -> bool:
	return _body != null and _head != null

## A line starts: the mouth follows `text` over `audio_s` seconds
func speak(text: String, audio_s: float) -> void:
	_text = text
	_audio_s = maxf(audio_s, 0.0)
	_t = 0.0
	speaking = _audio_s > 0.0 and text != ""
	_set_mouth(_shape_at(0.0))

## The voice stopped (the line ended or a deed line cut it): the mouth rests
func stop_speaking() -> void:
	speaking = false
	_set_mouth(0)

func gag(m: String) -> Control:
	return _gags.get(m, null)

## Holds the puppet still at `t` s into its mood (the gag too, no blink): for the mood checks and the pixel bar
func pose_still(t: float) -> void:
	set_process(false)
	_clock = t
	_mood_t = t
	blinking = false
	for g: Gag in _gags.values():
		g.set_process(false)
		g.t = t
		g.queue_redraw()
	queue_redraw()

func release_still() -> void:
	set_process(true)
	for g: Gag in _gags.values():
		g.set_process(true)

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_clock += delta
	_mood_t += delta
	if speaking:
		_t += delta
		if _t >= _audio_s:
			stop_speaking()
		else:
			_set_mouth(_shape_at(_t))
	if blinking:
		_blink_left -= delta
		if _blink_left <= 0.0:
			blinking = false
	else:
		_next_blink -= delta
		if _next_blink <= 0.0:
			blinking = true
			blinks += 1
			_blink_left = BLINK_S
			_next_blink = _rng.randf_range(BLINK_GAP.x, BLINK_GAP.y)
	queue_redraw()

func _set_mouth(shape: int) -> void:
	if shape != mouth and speaking:
		mouth_changes += 1
	mouth = shape

## The mouth shape at voice time t: the character the gibberish voice is on (a letter opens the mouth: round for o/u/w,
## wide for the other vowels, small for a consonant; the last letter of a three-letter blip closes it a little, so long
## words flap), rest on spaces and punctuation
func _shape_at(t: float) -> int:
	if _text == "" or _audio_s <= 0.0 or t >= _audio_s:
		return 0
	var i := clampi(int(t / _audio_s * _text.length()), 0, _text.length() - 1)
	var c := _text[i]
	if not _is_letter(c):
		return 0
	var run := 0
	var j := i - 1
	while j >= 0 and _is_letter(_text[j]):
		run += 1
		j -= 1
	if run % GibberishVoice.LETTERS_PER_BLIP == GibberishVoice.LETTERS_PER_BLIP - 1:
		return 1
	if VOWELS_ROUND.contains(c):
		return 3
	if VOWELS_WIDE.contains(c):
		return 2
	return 1

static func _is_letter(c: String) -> bool:
	var code := c.unicode_at(0)
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code >= 192

## The puppet's pixels per source pixel, and the transform from source pixels to this control
func crop_xf() -> Transform2D:
	var inner := size - Vector2(FRAME, FRAME) * 2.0
	var k := minf(inner.x / CROP_SIZE.x, inner.y / CROP_SIZE.y)
	var at := Vector2(FRAME, FRAME) + (inner - CROP_SIZE * k) * 0.5
	return Transform2D(0.0, Vector2(k, k), 0.0, at)

func face() -> Dictionary:
	return PortraitMoods.FACE.get(mood, PortraitMoods.FACE[PortraitMoods.DEFAULT])

## The head's transform in source pixels: the mood's tilt round the neck and its own loop, read in a 1 s glance:
## smug sways, furious shakes, panicking wobbles, plotting leans in, proud bounces, sulking sags (tests/suites/portrait.gd
## _motion_miss holds the numbers)
func head_xf() -> Transform2D:
	var rig: Dictionary = RIG.get(commander, {})
	if rig.is_empty():
		return Transform2D.IDENTITY
	var f := face()
	var pivot: Vector2 = rig.pivot
	var talk := 0.8 if mouth > 0 else 0.0 # the head nods a little on open vowels
	var off := Vector2(0.0, sin(_clock * TAU * 0.5) * 1.2 + talk)
	var rot := float(f.tilt) + sin(_clock * TAU * 0.35) * 1.2
	var grow := 1.0
	var mt := _mood_t
	match str(f.motion):
		"sway":
			rot += sin(mt * TAU * 0.6) * 3.0
		"shake":
			off.x += sin(mt * TAU * 3.4) * 6.5
		"wobble":
			rot += sin(mt * TAU * 2.2) * 8.0
		"lean": # in towards the viewer, slowly, and stays there
			var k := _ease_out(mt / 1.2)
			grow = 1.0 + 0.13 * k
			off.y += 4.0 * k
		"bounce":
			off.y -= absf(sin(mt * TAU * 1.6)) * 12.0
		"sag": # sinks and stays limp: no idle bob or sway
			off = Vector2(0.0, 18.0 * _ease_out(mt / 1.6) + talk)
			rot = float(f.tilt)
	return Transform2D(0.0, pivot + off) * Transform2D(deg_to_rad(rot), Vector2(grow, grow), 0.0, Vector2.ZERO) * Transform2D(0.0, -pivot)

static func _ease_out(x: float) -> float:
	return 1.0 - pow(1.0 - clampf(x, 0.0, 1.0), 3.0)

func _draw() -> void:
	var s := size
	var cream := FlagBadge.LETTER_COLOR
	draw_rect(Rect2(Vector2.ZERO, s), cream)
	draw_rect(Rect2(Vector2(FRAME, FRAME), s - Vector2(FRAME, FRAME) * 2.0), CommanderCast.colour(team))
	if not has_rig():
		return
	var rig: Dictionary = RIG[commander]
	var base := crop_xf()
	var f := face()
	var body_xf := _body_xf()
	draw_set_transform_matrix(base * body_xf)
	draw_texture(_body, Vector2.ZERO)
	# the mood backdrop over the painted room, then the figure again over it, then the head: so the backdrop sits behind
	var tint: Color = f.tint
	Backdrop.draw(self, commander, rig, mood, _mood_t)
	Backdrop.draw_figure(self, commander, rig, _body, tint)
	var hx := base * body_xf * head_xf()
	draw_set_transform_matrix(hx)
	draw_texture(_head, rig.head_at, tint)
	_draw_face(rig, f)
	# the mouth at 1.5x round its centre, so its shapes read at card size
	var m: Vector2 = rig.mouth
	draw_set_transform_matrix(hx * Transform2D(0.0, Vector2(1.5, 1.5), 0.0, m - m * 1.5))
	_draw_mouth(rig, f)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	# the frame's edge over the picture, so nothing a head tilt moves pokes out of it
	draw_rect(Rect2(Vector2(1, 1), s - Vector2(2, 2)), cream, false, FRAME)

func _draw_face(rig: Dictionary, f: Dictionary) -> void:
	var skin: Color = (rig.skin as Color) * (f.tint as Color) # the lids take the mood tint with the head
	var r: float = rig.eye_r
	# the cheeks' flush (furious, proud)
	if float(f.flush) > 0.0:
		for c: Vector2 in rig.cheeks:
			draw_circle(c, r * 2.2, Color(0.9, 0.15, 0.1, float(f.flush) * 0.55))
	# the eyes: pin pupils when panicking, then the lids (mood cover, or shut in a blink)
	var lids: Array = f.lids
	for i in 2:
		var eye: Vector2 = rig.eyes[i]
		if float(f.pupil) < 1.0:
			var wide := r * 0.95 * float(f.eye)
			draw_circle(eye, wide, Color(0.97, 0.96, 0.92))
			draw_circle(eye, r * 0.95 * float(f.pupil) * 0.6, INK)
			draw_arc(eye, wide, 0.0, TAU, 16, INK, 1.4)
		var cover := 1.0 if blinking else float(lids[i])
		if cover > 0.02:
			_draw_lid(eye, r, cover, skin)
	# the brows: thick dark wedges, inner ends up or down by mood at twice the table's travel (main's LOOK: they must
	# read at card size), both raised or lowered
	var bl: float = rig.brow_len * 1.3
	var bw: float = rig.brow_w * 2.0
	for i in 2:
		var eye: Vector2 = rig.eyes[i]
		var side := -1.0 if i == 0 else 1.0 # the inner end faces the nose
		var y := float(rig.brow_y) - float(f.brow_up) * 2.0
		var inner := Vector2(eye.x - side * bl * 0.3, y - float(f.brow_in) * 2.0)
		var outer := Vector2(eye.x + side * bl * 0.7, y + float(f.brow_in) * 0.6)
		var n := (outer - inner).orthogonal().normalized()
		var wedge := PackedVector2Array([inner + n * bw * 0.6, outer + n * bw * 0.2, outer - n * bw * 0.2, inner - n * bw * 0.6])
		_poly(wedge, rig.brow_ink)
		wedge.append(wedge[0])
		draw_polyline(wedge, INK, 1.4, true)


func _draw_lid(eye: Vector2, r: float, cover: float, skin: Color) -> void:
	if cover <= 0.02:
		return
	var edge := eye.y - r + 2.0 * r * cover
	var rr := r + 1.2
	# The lid above the middle is the cap of the circle over the line y = edge: the arc from one end of that chord
	# to the other (a half circle plus two corners crossed itself and failed to triangulate, 1116 engine errors).
	var t0 := asin(clampf((eye.y - edge) / rr, 0.0, 1.0))
	var pts := PackedVector2Array()
	for k in 13:
		var a := PI + t0 + (PI - 2.0 * t0) * k / 12.0
		pts.append(eye + Vector2(cos(a), sin(a)) * rr)
	if cover > 0.5: # the lid reaches below the middle: its edge is a line across the eye
		pts = PackedVector2Array([Vector2(eye.x - r - 1.2, eye.y - r - 1.2), Vector2(eye.x + r + 1.2, eye.y - r - 1.2),
			Vector2(eye.x + r + 1.2, edge), Vector2(eye.x - r - 1.2, edge)])
	_poly(pts, skin)
	draw_line(Vector2(eye.x - r - 1.0, edge), Vector2(eye.x + r + 1.0, edge), INK, 1.4)

func _draw_mouth(rig: Dictionary, f: Dictionary) -> void:
	var m: Vector2 = rig.mouth
	var w: float = rig.mouth_w
	if mouth > 0:
		var size_of := [Vector2.ZERO, Vector2(w * 0.32, 2.4), Vector2(w * 0.5, 4.6), Vector2(w * 0.28, 5.2)]
		var e: Vector2 = size_of[mouth]
		_ellipse(m + Vector2(0, 1), e + Vector2(1.6, 1.6), rig.mouth_bg)
		_ellipse(m + Vector2(0, 1), e, MOUTH_IN)
		if mouth >= 2:
			_ellipse(m + Vector2(0, 1 + e.y * 0.55), Vector2(e.x * 0.55, e.y * 0.35), TONGUE)
		_ellipse_line(m + Vector2(0, 1), e, INK)
		return
	var half := w * 0.5
	match str(f.mouth):
		"smile":
			_curve(m + Vector2(-half, -1), m + Vector2(0, 2.5), m + Vector2(half, -1))
		"grin":
			_ellipse(m + Vector2(0, 1), Vector2(half * 0.85, 3.4), Color(0.98, 0.96, 0.9))
			_curve(m + Vector2(-half, -1), m + Vector2(0, 4.0), m + Vector2(half, -1))
		"frown":
			_curve(m + Vector2(-half, 2.5), m + Vector2(0, -1.5), m + Vector2(half, 2.5))
		"o":
			_ellipse(m + Vector2(0, 1), Vector2(w * 0.2, 3.6), MOUTH_IN)
		"smirk":
			_curve(m + Vector2(-half * 0.8, 1), m + Vector2(half * 0.2, 1.5), m + Vector2(half, -2.5))
		_:
			draw_line(m + Vector2(-half * 0.8, 0), m + Vector2(half * 0.8, 0), INK, 1.6)

# Every filled shape goes through here: a shape that folds onto itself (a squashed gag frame) is skipped instead of
# printing "Invalid polygon data, triangulation failed." once a frame.
func _poly(pts: PackedVector2Array, col: Color) -> void:
	if Geometry2D.triangulate_polygon(pts).is_empty():
		return
	draw_colored_polygon(pts, col)

func _body_xf() -> Transform2D:
	var breathe := 1.0 + sin(_clock * TAU * 0.3) * 0.006 + (0.02 if mood == "proud" else 0.0)
	return Transform2D(0.0, Vector2(CROP_SIZE.x * 0.5, CROP_SIZE.y)) * Transform2D(0.0, Vector2(breathe, breathe), 0.0, Vector2.ZERO) \
		* Transform2D(0.0, -Vector2(CROP_SIZE.x * 0.5, CROP_SIZE.y))

func _curve(a: Vector2, mid: Vector2, b: Vector2) -> void:
	var pts := PackedVector2Array()
	for k in 9:
		var t := k / 8.0
		pts.append(a.lerp(mid, t).lerp(mid.lerp(b, t), t))
	draw_polyline(pts, INK, 1.8, true)

func _ellipse(c: Vector2, r: Vector2, col: Color) -> void:
	var pts := PackedVector2Array()
	for k in 16:
		var a := TAU * k / 16.0
		pts.append(c + Vector2(cos(a) * r.x, sin(a) * r.y))
	_poly(pts, col)

func _ellipse_line(c: Vector2, r: Vector2, col: Color) -> void:
	var pts := PackedVector2Array()
	for k in 17:
		var a := TAU * k / 16.0
		pts.append(c + Vector2(cos(a) * r.x, sin(a) * r.y))
	draw_polyline(pts, col, 1.2, true)

## The duck's squeak: a short rising rubber whistle made in code (a non-voice sound; D8 is about voices)
static func squeak_stream() -> AudioStreamWAV:
	if _squeak_stream:
		return _squeak_stream
	var rate := 16000
	var n := int(rate * 0.16)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	for i in n:
		var t := float(i) / rate
		var hz := 900.0 + 700.0 * sin(PI * t / 0.16)
		phase += TAU * hz / rate
		var env := minf(1.0, t / 0.01) * minf(1.0, (0.16 - t) / 0.04)
		var v := (sin(phase) + 0.35 * sin(phase * 2.0)) * 0.35 * env
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
	_squeak_stream = AudioStreamWAV.new()
	_squeak_stream.format = AudioStreamWAV.FORMAT_16_BITS
	_squeak_stream.mix_rate = rate
	_squeak_stream.data = data
	return _squeak_stream

func squeak() -> void:
	if _squeak and _squeak.is_inside_tree():
		_squeak.play()

## One prop gag: drawn in the puppet's source pixels, over the head and body; it plays while its mood is on the card.
## Each is at least a quarter of the portrait tall in its still pose and moves (main's LOOK, 2026-11-26); it may leave
## the painted oval. extent() is the box of every visible shape it drew last frame, in puppet pixels (the checks read it).
class Gag extends Control:
	var puppet: PortraitPuppet = null
	var mood: String = ""
	var kind: String = ""
	var t: float = 0.0
	## Frames this gag drew (the checks read it: a gag node that never draws is no gag)
	var drawn: int = 0
	var squeaks: int = 0
	var _x := Transform2D.IDENTITY
	var _ext := Rect2()
	var _any: bool = false

	func restart() -> void:
		t = 0.0
		squeaks = 0
		queue_redraw()

	func extent() -> Rect2:
		return _ext if _any else Rect2()

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			return
		t += delta
		if kind == "duck_squeak" and squeaks < 3 and t > 0.45 + squeaks * 1.3:
			squeaks += 1
			puppet.squeak()
		queue_redraw()

	func _draw() -> void:
		_any = false
		_ext = Rect2()
		if puppet == null or not puppet.has_rig() or kind == "":
			return
		drawn += 1
		var rig: Dictionary = PortraitPuppet.RIG[puppet.commander]
		var base := puppet.crop_xf()
		var hx := base * puppet._body_xf() * puppet.head_xf()
		var pop := _ease(t / 0.35) # props pop in over 0.35 s
		_xf(base)
		match kind:
			"duck_squeak": # a big rubber duck in sunglasses rises from the foam, bobs and squeaks
				var y := 236.0 - 30.0 * pop + sin(t * TAU * 1.4) * 4.0
				var squash := 1.0 + (0.18 if fmod(t - 0.45, 1.3) < 0.12 and t > 0.45 else 0.0)
				_at(base, Vector2(176, y), 2.6)
				_duck(squash)
				_xf(base)
				_rings(Vector2(150, y - 62), t)
			"medal_pin": # a big gold medal on a ribbon swings on the beard; a gold star pops over the commander (no duck:
				# the duck is smug's, main's LOOK on r1)
				_xf(hx)
				_medal(Vector2(120, 150), pop, sin(t * TAU * 0.9) * 0.08, t)
				_xf(base)
				_star(Vector2(44, 70), 26.0 * pop * (1.0 + 0.08 * sin(t * TAU * 1.5)), t * 0.8)
				_sparkles(Vector2(120, 46), 4, 90.0)
			"bath_boil": # the bath boils and steam jets from both ears
				for k in 7:
					var ph := fmod(t * 1.6 + k * 0.37, 1.0)
					_bubble(Vector2(30 + k * 27 + sin(k * 2.1) * 6, 204 - ph * 44), 4.0 + 6.0 * ph, 1.0 - ph)
				_xf(hx)
				for e: Vector2 in rig.ears:
					_steam(e + Vector2(-8 if e.x < 120 else 8, -6), t, 2.2, e.x < 120)
			"telescope": # the telescope comes up to the narrowed eye, with a glint
				_xf(hx)
				var eye: Vector2 = rig.eyes[1]
				var a := eye + Vector2(6, -4)
				var b := a + Vector2(30, -78) * pop # steep, so the lens and its glint stay on the card (r2 ran off it)
				_telescope(a, b, 2.3)
				_glint(b + Vector2(0, 2), t + 0.3, 2.0) # on the lens
			"boat_sink": # the toy boat noses under the foam with a splash, bubbles rise, and sweat flies off the head
				var sink := minf(1.0, t / 0.8)
				var bob := sin(t * TAU * 1.3) * 2.0
				_at(base, Vector2(46, 196 + 6.0 * sink + bob), 2.6, -0.15 - 0.45 * sink + sin(t * TAU * 1.3) * 0.06)
				_boat()
				_xf(base)
				_foam(Vector2(46, 210), 34.0)
				_splash(Vector2(46, 204), t)
				for k in 4:
					_bubble(Vector2(26 + k * 14, 200 - fmod(t * 1.6 + k * 0.27, 1.0) * 40.0), 4.0 + k % 2 * 2.0, 0.9)
				_xf(hx)
				_sweat(rig, t, 2.0)
			"rain_cloud": # a big rain cloud over the hat
				_xf(hx)
				_cloud(Vector2(rig.hat_top) + Vector2(0, 20), t, 2.0)
			"rag_polish": # the rag polishes the kettle, which gleams
				var swipe := sin(t * TAU * 1.5) * 22.0
				_at(base, Vector2(rig.kettle) + Vector2(swipe, 0), 2.0)
				_rag(swipe * 0.02, false)
				_xf(base)
				_glint(Vector2(rig.kettle) + Vector2(26, -16), t * 1.5 + 0.3, 2.2)
				for k in 4: # the gleam rises off the kettle
					var ph := fmod(t * 0.7 + k * 0.25, 1.0)
					var at := Vector2(rig.kettle) + Vector2(sin(k * 2.0) * 22.0, -40.0 - k * 26.0 - ph * 10.0)
					_spark(at, 3.0 + 5.0 * sin(ph * PI), Color(1.0, 0.92, 0.5, 0.9))
			"kettle_boil", "kettle_whistle":
				var hard := kind == "kettle_whistle"
				_steam(Vector2(rig.spout), t * (2.0 if hard else 1.3), 2.6 if hard else 2.2, false)
				var rattle := sin(t * TAU * 11.0) * 3.0 if not hard else 0.0
				_lid(Vector2(rig.lid) + Vector2(rattle, -absf(rattle) * 1.5))
				if hard:
					_streaks(Vector2(rig.spout), t)
					_xf(hx)
					_sweat(rig, t, 2.0)
				else:
					for k in 4: # the boil-over drips down the kettle
						var ph := fmod(t * 1.2 + k * 0.25, 1.0)
						_circle(Vector2(rig.lid) + Vector2(-14 + k * 9, 6 + ph * 40), 3.5, Color(0.82, 0.92, 1.0, 1.0 - ph))
					_xf(hx)
					for e: Vector2 in rig.ears:
						_steam(e + Vector2(-6 if e.x < 128 else 6, -6), t, 1.6, e.x < 128)
			"spyglass_glint": # a thought cloud with the secret plan (a map, a dashed path, an X); the spyglass glints
				_xf(hx)
				_thought(pop, t)
				_glint(rig.spyglass + Vector2(-5, 0), t * 1.2 + 0.4, 1.9) # its full flash stays on the card
			"steam_heart": # the kettle steams a big heart; a gold star pops
				_steam(Vector2(rig.spout), t, 1.4, false)
				var up := fmod(t * 0.45, 1.0)
				_heart(Vector2(rig.spout) + Vector2(6, -30 - 80 * up), 16.0 + 8.0 * up, 1.0 - up * 0.6)
				_star(Vector2(196, 44), 24.0 * pop * (1.0 + 0.08 * sin(t * TAU * 1.5)), t * 0.8)
			"rag_droop": # the rag droops over the kettle under a big rain cloud
				_at(base, Vector2(rig.kettle) + Vector2(-6, -46), 2.0)
				_rag(0.0, true)
				_xf(hx)
				_cloud(Vector2(rig.hat_top) + Vector2(0, 10), t, 2.0)
		_xf(Transform2D.IDENTITY)

	# ---- drawing that keeps the extent: every shape goes through these -------------------------------------------
	func _xf(m: Transform2D) -> void:
		_x = m
		draw_set_transform_matrix(m)

	## Local units at `at`, `s` times the source pixels, turned by `rot`
	func _at(m: Transform2D, at: Vector2, s: float, rot: float = 0.0) -> void:
		_xf(m * Transform2D(rot, Vector2(s, s), 0.0, at))

	func _mark(p: Vector2, r: float, a: float) -> void:
		if a < 0.25: # a faded shape is not seen
			return
		var q := _x * p
		var rr := r * _x.get_scale().x
		var box := Rect2(q - Vector2(rr, rr), Vector2(rr, rr) * 2.0)
		_ext = _ext.merge(box) if _any else box
		_any = true

	func _poly(pts: PackedVector2Array, col: Color) -> void:
		if Geometry2D.triangulate_polygon(pts).is_empty():
			return
		draw_colored_polygon(pts, col)
		for p in pts:
			_mark(p, 0.0, col.a)

	func _circle(c: Vector2, r: float, col: Color) -> void:
		draw_circle(c, r, col)
		_mark(c, r, col.a)

	func _line(a: Vector2, b: Vector2, col: Color, w: float) -> void:
		draw_line(a, b, col, w)
		_mark(a, w * 0.5, col.a)
		_mark(b, w * 0.5, col.a)

	func _outline(pts: PackedVector2Array, col: Color, w: float) -> void:
		draw_polyline(pts, col, w, true)
		for p in pts:
			_mark(p, w * 0.5, col.a)

	func _ease(x: float) -> float:
		return 1.0 - pow(1.0 - clampf(x, 0.0, 1.0), 3.0)

	func _oval(c: Vector2, r: Vector2, col: Color, ink: bool = true) -> void:
		var pts := PackedVector2Array()
		for k in 20:
			var a := TAU * k / 20.0
			pts.append(c + Vector2(cos(a) * r.x, sin(a) * r.y))
		_poly(pts, col)
		if ink:
			pts.append(pts[0])
			_outline(pts, PortraitPuppet.INK, 1.6)

	# ---- the props, in local units (_at) or source pixels ------------------------------------------------------------
	func _duck(squash: float) -> void: # in sunglasses (smug's)
		var yellow := Color("f6cf3a")
		_oval(Vector2.ZERO, Vector2(17 * squash, 11 / squash), yellow)
		_oval(Vector2(-9, -13 / squash), Vector2(8, 8), yellow)
		_poly(PackedVector2Array([Vector2(-16, -14), Vector2(-26, -11), Vector2(-16, -9)]), Color("f08a24"))
		draw_arc(Vector2(6, -2), 6.0, 0.3, 2.2, 6, Color("d9a91e"), 2.0) # the wing
		_line(Vector2(-17, -16 / squash), Vector2(-3, -16 / squash), PortraitPuppet.INK, 1.2)
		_oval(Vector2(-13, -15 / squash), Vector2(3.4, 2.4), PortraitPuppet.INK, false)
		_oval(Vector2(-6, -15 / squash), Vector2(3.4, 2.4), PortraitPuppet.INK, false)

	func _rings(c: Vector2, time: float) -> void: # the squeak, as rings off the duck's bill
		for k in 3:
			var ph := fmod(time * 1.2 + k * 0.33, 1.0)
			var r := 6.0 + ph * 18.0
			var col := Color(1, 1, 1, 0.9 * (1.0 - ph))
			draw_arc(c, r, PI * 1.05, PI * 1.6, 8, col, 2.5)
			_mark(c + Vector2(-r * 0.5, -r * 0.7), 1.0, col.a)

	func _bubble(c: Vector2, r: float, a: float) -> void:
		_circle(c, r, Color(0.92, 0.97, 1.0, 0.75 * a))
		draw_arc(c, r, 0.0, TAU, 12, Color(0.45, 0.6, 0.75, a), 1.0)
		draw_circle(c + Vector2(-r * 0.35, -r * 0.35), r * 0.25, Color(1, 1, 1, a))

	func _steam(from: Vector2, time: float, strength: float, left: bool) -> void:
		for k in 5:
			var ph := fmod(time + k * 0.2, 1.0)
			var drift := (-1.0 if left else 1.0) * ph * 10.0 * strength
			var c := from + Vector2(drift + sin(ph * 9.0 + k) * 3.0, -ph * 34.0 * strength)
			_circle(c, (3.5 + ph * 7.0) * strength, Color(1, 1, 1, 0.85 * (1.0 - ph)))

	func _telescope(a: Vector2, b: Vector2, w: float) -> void: # eyepiece at a, lens at b; a tapered brass tube
		if a.distance_to(b) < 4.0:
			return
		var d := (b - a).normalized()
		var n := Vector2(-d.y, d.x)
		var eye := a + d * 6.0 * w # the eyepiece: a short dark cap the eye looks into
		_quad(a - n * 2.6 * w, a + n * 2.6 * w, eye + n * 2.6 * w, eye - n * 2.6 * w, Color("3a2a20"))
		for seg: Vector3 in [Vector3(0.0, 0.42, 4.0), Vector3(0.42, 0.74, 5.0), Vector3(0.74, 1.0, 6.2)]: # draw tubes
			var p := eye.lerp(b, seg.x)
			var q := eye.lerp(b, seg.y)
			_quad(p - n * seg.z * w, p + n * seg.z * w, q + n * seg.z * w, q - n * seg.z * w, Color("d9a93a"))
			_line(p + n * (seg.z - 1.6) * w, q + n * (seg.z - 1.6) * w, Color("f6e08a"), 1.4 * w) # the shine
			_line(q - n * (seg.z + 0.6) * w, q + n * (seg.z + 0.6) * w, Color("8a5a1e"), 2.0 * w) # the brass band
		_oval_at(b, Vector2(2.2, 6.6) * w, d, Color("8fd0ff")) # the lens, seen edge-on
		_circle(b - n * 2.6 * w, 1.6 * w, Color(1, 1, 1, 0.95)) # its glint

	func _quad(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, col: Color) -> void:
		var pts := PackedVector2Array([p0, p1, p2, p3])
		_poly(pts, col)
		pts.append(p0)
		_outline(pts, PortraitPuppet.INK, 1.4)

	func _oval_at(c: Vector2, r: Vector2, along: Vector2, col: Color) -> void: # an ellipse whose x axis runs `along`
		var n := Vector2(-along.y, along.x)
		var pts := PackedVector2Array()
		for k in 16:
			var a := TAU * k / 16.0
			pts.append(c + along * cos(a) * r.x + n * sin(a) * r.y)
		_poly(pts, col)
		pts.append(pts[0])
		_outline(pts, PortraitPuppet.INK, 1.4)

	func _glint(at: Vector2, time: float, s: float) -> void:
		var k := sin(fmod(time, 1.2) / 1.2 * PI)
		var r := (3.0 + 7.0 * k) * s
		var col := Color(1, 1, 0.85, k)
		_line(at - Vector2(r, 0), at + Vector2(r, 0), col, 2.0 * s)
		_line(at - Vector2(0, r), at + Vector2(0, r), col, 2.0 * s)
		_circle(at, 2.0 * k * s, col)

	func _boat() -> void: # a red toy boat with a white sail, inked, so it reads as a boat at card size
		var hull := PackedVector2Array([Vector2(-15, -1), Vector2(15, -1), Vector2(10, 8), Vector2(-10, 8)])
		_poly(hull, Color("c8362c"))
		_line(Vector2(-13, 2), Vector2(13, 2), Color("f4f1ea"), 1.6) # the stripe
		hull.append(hull[0])
		_outline(hull, PortraitPuppet.INK, 1.0)
		_line(Vector2(0, -1), Vector2(0, -24), PortraitPuppet.INK, 1.4)
		var sail := PackedVector2Array([Vector2(1.5, -23), Vector2(13, -4), Vector2(1.5, -4)])
		_poly(sail, Color("f4f1ea"))
		sail.append(sail[0])
		_outline(sail, PortraitPuppet.INK, 1.0)

	func _foam(c: Vector2, w: float) -> void: # the foam the boat sinks into, drawn over its lower half
		for k in 6:
			var x := c.x - w * 0.5 + w * k / 5.0
			_circle(Vector2(x, c.y + sin(k * 1.9) * 2.0), 7.0 + (k % 2) * 2.0, Color(0.97, 0.98, 1.0))

	func _splash(c: Vector2, time: float) -> void: # drops thrown up round the boat, inked so they read on cream
		for k in 6:
			var ph := fmod(time * 1.5 + k * 0.167, 1.0)
			var side := -1.0 if k % 2 == 0 else 1.0
			var at := c + Vector2(side * (6.0 + ph * 22.0 + k * 2.0), -ph * 34.0 + ph * ph * 30.0)
			_circle(at, 3.4, Color(PortraitPuppet.INK, 1.0 - ph))
			_circle(at, 2.4, Color(0.7, 0.88, 1.0, 1.0 - ph))

	func _sweat(rig: Dictionary, time: float, s: float) -> void:
		for k in 4:
			var ph := fmod(time * 1.4 + k * 0.25, 1.0)
			var side := -1.0 if k % 2 == 0 else 1.0
			var at := Vector2(rig.pivot) + Vector2(side * (34 + ph * 18) * (1.0 + 0.3 * (s - 1.0)), -76 + ph * 34 + k * 6)
			var col := Color(0.6, 0.85, 1.0, 1.0 - ph)
			var ink := Color(PortraitPuppet.INK, 1.0 - ph) # an ink rim: light blue alone vanishes on the cream wall
			_poly(PackedVector2Array([at + Vector2(0, -7.4) * s, at + Vector2(4.2, 1.4) * s, at + Vector2(-4.2, 1.4) * s]), ink)
			_circle(at + Vector2(0, 1.2) * s, 4.2 * s, ink)
			_poly(PackedVector2Array([at + Vector2(0, -6) * s, at + Vector2(3.2, 1) * s, at + Vector2(-3.2, 1) * s]), col)
			_circle(at + Vector2(0, 1.2) * s, 3.2 * s, col)

	func _cloud(at: Vector2, time: float, s: float) -> void:
		var grey := Color("8a9099")
		for k in 7: # the rain first, under the cloud
			var ph := fmod(time * 1.8 + k * 0.17, 1.0)
			var x := at.x + (-21 + k * 7) * s
			_line(Vector2(x, at.y + (8 + ph * 26) * s), Vector2(x - 1.5 * s, at.y + (13 + ph * 26) * s), Color(0.45, 0.65, 0.95, 1.0 - ph), 1.6 * s)
		var puffs := [Vector3(-14, 2, 9), Vector3(0, -4, 12), Vector3(15, 2, 9), Vector3(0, 5, 10)]
		for c: Vector3 in puffs:
			_circle(at + Vector2(c.x, c.y) * s, (c.z + 1.4) * s, PortraitPuppet.INK)
		for c: Vector3 in puffs:
			draw_circle(at + Vector2(c.x, c.y) * s, c.z * s, grey)

	func _rag(swing: float, droop: bool) -> void:
		var pts := PackedVector2Array([Vector2(-16, -6), Vector2(14, -8 + swing * 20), Vector2(16, 6), Vector2(-14, 8)])
		if droop:
			pts = PackedVector2Array([Vector2(-14, -4), Vector2(14, -4), Vector2(10, 22), Vector2(0, 16), Vector2(-10, 24)])
		_poly(pts, Color("3d6fb6")) # a blue-and-white tea towel (a white rag read as a label or a flag on r1)
		for k in 3:
			var y := -1.0 + k * 5.0 + (6.0 if droop and k > 0 else 0.0)
			_line(Vector2(-12, y), Vector2(12, y - 1.0), Color("f4f1ea"), 1.8)
		pts.append(pts[0])
		_outline(pts, PortraitPuppet.INK, 1.5)

	func _medal(top: Vector2, pop: float, swing: float, time: float) -> void: # a ribbon from the chin, a gold disc
		if pop < 0.05:
			return
		var k := pop
		var hang := Transform2D(swing, top)
		var red := Color("c8362c")
		var white := Color("f4f1ea")
		var blue := Color("2f5fa8")
		for side: float in [-1.0, 1.0]: # the ribbon: two tails meeting at the disc, striped red-white-blue
			var p0 := hang * Vector2(side * 16.0 * k, 0.0)
			var p1 := hang * Vector2(side * 4.0 * k, 22.0 * k)
			var w := Vector2(7.0 * k, 0.0)
			_quad(p0 - w, p0 + w, p1 + w * 0.6, p1 - w * 0.6, red)
			_line(p0, p1, white, 3.6 * k)
			_line(p0, p1, blue, 1.6 * k)
		var c := hang * Vector2(0.0, 36.0 * k)
		_circle(c, 17.0 * k, PortraitPuppet.INK)
		_circle(c, 15.4 * k, Color("e9b82a"))
		_circle(c, 11.0 * k, Color("f6d35a"))
		_star(c, 8.5 * k, 0.0)
		_glint(c + Vector2(9, -9) * k, time * 1.1 + 0.2, 1.4)

	func _lid(at: Vector2) -> void:
		_oval(at, Vector2(15, 4), Color("b8683a"))
		_circle(at + Vector2(0, -5), 3.0, Color("8a4a2a"))

	func _streaks(from: Vector2, time: float) -> void:
		for k in 4:
			var ph := fmod(time * 3.0 + k * 0.25, 1.0)
			var a := from + Vector2(6 + ph * 26, -8 - k * 8)
			_line(a, a + Vector2(14, -3), Color(1, 1, 1, 1.0 - ph), 2.5)

	func _heart(at: Vector2, r: float, a: float) -> void:
		var pink := Color(0.95, 0.35, 0.45, a)
		_circle(at + Vector2(-r * 0.5, 0), r * 0.55, pink)
		_circle(at + Vector2(r * 0.5, 0), r * 0.55, pink)
		_poly(PackedVector2Array([at + Vector2(-r * 1.02, r * 0.15), at + Vector2(r * 1.02, r * 0.15), at + Vector2(0, r * 1.2)]), pink)

	func _spark(c: Vector2, r: float, col: Color) -> void:
		_line(c - Vector2(r, 0), c + Vector2(r, 0), col, 2.0)
		_line(c - Vector2(0, r), c + Vector2(0, r), col, 2.0)

	func _sparkles(at: Vector2, n: int, spread: float) -> void:
		for k in n:
			var ph := fmod(t * 0.9 + k * 0.29, 1.0)
			var c := at + Vector2(cos(k * 2.4) * spread * 0.5, sin(k * 1.7) * spread * 0.3 - ph * 10.0)
			_spark(c, 2.0 + 4.0 * sin(ph * PI), Color(1.0, 0.9, 0.4, sin(ph * PI)))

	func _star(c: Vector2, r: float, turn: float) -> void: # a five-point gold star (proud)
		if r < 1.0:
			return
		var pts := PackedVector2Array()
		for k in 10:
			var a := -PI * 0.5 + TAU * k / 10.0 + sin(turn) * 0.2
			pts.append(c + Vector2(cos(a), sin(a)) * (r if k % 2 == 0 else r * 0.45))
		_poly(pts, Color("f6c42e"))
		pts.append(pts[0])
		_outline(pts, PortraitPuppet.INK, 1.8)

	func _thought(pop: float, time: float) -> void: # Rook's plan: a thought cloud with a map in it
		var c := Vector2(48, 50)
		var k := pop * (1.0 + 0.04 * sin(time * TAU * 0.8))
		var white := Color(0.98, 0.97, 0.93)
		for d: Vector3 in [Vector3(84, 104, 3.5), Vector3(72, 92, 5.5)]:
			_circle(Vector2(d.x, d.y), d.z + 1.2, PortraitPuppet.INK)
			_circle(Vector2(d.x, d.y), d.z, white)
		var puffs := [Vector3(-24, 6, 16), Vector3(-8, -14, 18), Vector3(16, -10, 17), Vector3(26, 10, 15), Vector3(2, 14, 18)]
		for p: Vector3 in puffs:
			_circle(c + Vector2(p.x, p.y) * k, (p.z + 1.6) * k, PortraitPuppet.INK)
		for p: Vector3 in puffs:
			draw_circle(c + Vector2(p.x, p.y) * k, p.z * k, white)
		if pop < 0.6:
			return
		var paper := PackedVector2Array([c + Vector2(-22, -14), c + Vector2(22, -16), c + Vector2(24, 14), c + Vector2(-20, 16)])
		_poly(paper, Color("e9d39a"))
		var path := [Vector2(-16, 10), Vector2(-8, 0), Vector2(2, 6), Vector2(10, -6)]
		for i in path.size() - 1:
			draw_line(c + path[i], c + path[i + 1], Color("8a2a20"), 1.6)
		var x := c + Vector2(13, -8)
		draw_line(x + Vector2(-4, -4), x + Vector2(4, 4), Color("c8362c"), 2.4)
		draw_line(x + Vector2(-4, 4), x + Vector2(4, -4), Color("c8362c"), 2.4)

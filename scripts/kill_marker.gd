class_name KillMarker
extends Control
# The kill confirm (GAME_DESIGN 7.3, combat report 4.4; lane killmark): what the player sees and hears when the match
# names them as the killer (GameManager.unit_killed): offline the local kill, on a net client the server's EV_KILL,
# in "Watch the finish" the followed unit's kills (scripts/killmark/killmark_replay.gd). It must read at once as
# "I got him", apart from both hit X's (scripts/hit_marker.gd):
#   - a gold ring broken at the diagonals, with a tick out at each cardinal point: a sight, not an X. The X's arms
#     run through the four gaps, so a killing headshot's red X never covers it. Gold, not red: it stays apart from
#     the head X by brightness too (about 3x its luminance), for a player who cannot tell red from orange.
#   - the pop word "KO!" right of the crosshair, outside the aim box, in the game's own type.
#   - its own sound player (a rising three-note sting), so a flag chime in the same frame cannot cut it.
# Sizes are shares of the canvas height, so it reads the same on a 1080p monitor and on a portrait phone (where the
# 1280-wide canvas makes a fixed pixel size a quarter as tall). Drawn in code, no art asset.
# The node sits at the screen centre with zero size, so (0, 0) is the crosshair point.

const COLOR := Color(1.0, 0.82, 0.25) # KillFeed.GOLD: the same gold marks the player's own kill in the feed
const OUTLINE_COLOR := Color(0.0, 0.0, 0.0, 0.6)
const RING_SHARE: float = 0.042 # the ring's radius, a share of the canvas height (30 px on a 720 px canvas)
const RADIUS: float = RING_SHARE * 720.0 # the same radius in px of the 720 px base canvas (combat_feel reads it: a ring outside the head X)
const RING_WIDTH_SHARE: float = 0.0075
const TICK_SHARE: float = 0.016 # each tick's length beyond the ring
const TICK_WIDTH_SHARE: float = 0.009
const ARC_HALF_DEG: float = 25.0 # each arc spans 50 deg round a cardinal point: 40 deg gaps on the diagonals
const CENTRES_DEG: Array[float] = [0.0, 90.0, 180.0, 270.0]
const HOLD_SECONDS: float = 0.6 # fully visible
const FADE_SECONDS: float = 0.35 # then gone by 0.95 s: it must not hide the next target for long
const POP: float = 1.45
const POP_SECONDS: float = 0.12
const WORD := "KO!"
const WORD_PX_SHARE: float = 0.064 # the type size; its cap height is about 0.7 of it (4.5 % of the height)
const WORD_X_SHARE: float = 0.075 # the word's left edge, right of the aim box (0.05 of the height)
const WORD_CAP: float = 0.72 # the cap height of the default type, a share of its size (measured on rendered frames)
const SOUND: AudioStream = preload("res://assets/audio/kill_ko.wav")
const SOUND_DB: float = -3.0

## How many kills this marker has shown (the staged tests count it)
var shown: int = 0
## How many times the kill sound has started
var sounds_played: int = 0
var word: String = WORD
var sound := AudioStreamPlayer.new()
var _tween: Tween = null

func _init() -> void:
	name = "KillMarker"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	sound.stream = SOUND
	sound.volume_db = SOUND_DB
	sound.bus = &"UI"
	sound.max_polyphony = 2 # a second kill rings over the first
	add_child(sound)

func _ready() -> void:
	# anchors AND offsets: set_anchors_preset alone moves the anchors and keeps the node where it was, the screen's
	# top-left corner, so the marker was drawn under the minimap and never at the crosshair (killmark suite, check 9)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	size = Vector2.ZERO
	modulate.a = 0.0
	get_viewport().size_changed.connect(queue_redraw) # every size is a share of the height

func flash(_headshot: bool = false) -> void:
	shown += 1
	if _tween:
		_tween.kill()
	modulate.a = 1.0
	scale = Vector2.ONE * POP
	queue_redraw()
	if NetServer.lean: # the HUD is disabled there: its tweens never end (feature leaks)
		return
	sound.play()
	sounds_played += 1
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(self, "scale", Vector2.ONE, POP_SECONDS).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 0.0, FADE_SECONDS).set_delay(HOLD_SECONDS).set_ease(Tween.EASE_IN)

func is_showing() -> bool:
	return modulate.a > 0.02

## The stroke at canvas height `h`, at scale 1: {arcs: [[centre_deg, half_deg, radius, width]], ticks: [[from, to,
## width]]}. _draw draws exactly this; the killmark suite measures it.
static func geometry(h: float) -> Dictionary:
	var r := RING_SHARE * h
	var arcs: Array = []
	var ticks: Array = []
	for c in CENTRES_DEG:
		arcs.append([c, ARC_HALF_DEG, r, RING_WIDTH_SHARE * h])
		var d := Vector2.from_angle(deg_to_rad(c))
		ticks.append([d * r, d * (r + TICK_SHARE * h), TICK_WIDTH_SHARE * h])
	return {"arcs": arcs, "ticks": ticks}

func word_font() -> Font:
	return get_theme_default_font()

func word_px(h: float) -> int:
	return maxi(12, roundi(WORD_PX_SHARE * h))

## The cap height of the word at canvas height `h`
func word_cap(h: float) -> float:
	return word_px(h) * WORD_CAP

## The word's box at scale 1 (its ascent and descent), right of the crosshair and centred on its line
func word_rect(h: float) -> Rect2:
	var font := word_font()
	var px := word_px(h)
	var sz := font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
	var baseline := word_cap(h) * 0.5
	return Rect2(Vector2(WORD_X_SHARE * h, baseline - font.get_ascent(px)), sz)

## Everything drawn at the pop's full size, round the node's own spot
func bounds(h: float) -> Rect2:
	var r := (RING_SHARE + TICK_SHARE + TICK_WIDTH_SHARE) * h
	var all := Rect2(-r, -r, 2.0 * r, 2.0 * r).merge(word_rect(h))
	return Rect2(all.position * POP, all.size * POP)

## Where it draws now (the death screen's overlap check)
func drawn_rects() -> Array:
	if not is_showing():
		return []
	var h := get_viewport_rect().size.y
	var r := (RING_SHARE + TICK_SHARE) * h
	var at := get_global_rect().position
	return [Rect2(at - Vector2(r, r) * scale, Vector2(r, r) * 2.0 * scale), Rect2(at + word_rect(h).position * scale, word_rect(h).size * scale)]

func _draw() -> void:
	var h := get_viewport_rect().size.y
	var g := geometry(h)
	for pass_i in 2:
		var dark := pass_i == 0
		for arc: Array in g["arcs"]:
			var c := deg_to_rad(arc[0])
			var half := deg_to_rad(arc[1])
			draw_arc(Vector2.ZERO, arc[2], c - half, c + half, 16, OUTLINE_COLOR if dark else COLOR, arc[3] + (2.0 if dark else 0.0), true)
		for tk: Array in g["ticks"]:
			var d: Vector2 = (tk[1] - tk[0]).normalized()
			draw_line(tk[0] - (d if dark else Vector2.ZERO), tk[1] + (d if dark else Vector2.ZERO), OUTLINE_COLOR if dark else COLOR, tk[2] + (2.0 if dark else 0.0), true)
	var font := word_font()
	var px := word_px(h)
	var at := Vector2(WORD_X_SHARE * h, word_cap(h) * 0.5)
	draw_string_outline(font, at, word, HORIZONTAL_ALIGNMENT_LEFT, -1, px, maxi(4, roundi(px * 0.14)), OUTLINE_COLOR)
	draw_string(font, at, word, HORIZONTAL_ALIGNMENT_LEFT, -1, px, COLOR)

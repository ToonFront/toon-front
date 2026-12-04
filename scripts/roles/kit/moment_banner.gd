class_name MomentBanner
extends Control
# Lane moments: what the player hears and reads when a Q is called (BigMoment). One banner under the top band names
# the Q for BANNER_SECONDS: "BOARDING PARTY" for the caller's crew with the crew's cue under it, "ENEMY BOARDING
# PARTY" for the other crew with the counter under it. The own crew hears the bright version of the Q's call sound,
# the other crew a darker one (tools/make_kit_sounds.py: objects only, no voice, D8). Presentation only.
#
# BANNERS ARE RARE, SOUNDS ARE NOT (main's ruling M-10): the call sound plays for everybody as a 3D sound from the
# Q's place, so distance and side tell where. The full banner shows only to a viewer within NEAR_M of the Q's area
# centre (it threatens or helps him). An own-crew call farther away is one small line under the crew row (who, which
# Q) for NOTE_SECONDS, so a player can still time a combo; an enemy call farther away shows nothing.
#
# It is ONE line, the name and the cue side by side, right under the top banner (main's ruling 12-04): the foe you lunge at
# stands in the middle of the screen with its head near 20 % of the height, so the banner stays above that (calmhud plants a
# melee-range foe under it). No KO star is counted there (slapstick's top band), and it is hidden when its time is up. The call sound plays on the SFX bus at a lower
# peak than the kill sound (the suite `moments` prints both).

const GROUP := &"moment_banner"
const BANNER_SECONDS: float = 2.0
## The banner's line stands this far under the top banner (px); the name and the cue are GAP_PX apart
const BELOW_PX: float = 2.0
const GAP_PX: float = 12.0
const TITLE_FONT: int = 22
const SUB_FONT: int = 16
const OWN := Color("ffd98a") # kit.PALETTE glass_warm
const FOE := Color("c2603c") # kit.PALETTE tile_a
const INK := Color(0.05, 0.06, 0.08, 0.95)
## Linear gain of a call against the file's peak: the calls are made at peak 0.7 like the kill sound, and play lower
## The ready glow: the gold rim's width past the head, the tag's font and width
const READY_RIM_PX: float = 3.0
const TAG_FONT: int = 9
const TAG_W: float = 22.0
## M-15: a call is >= 2 dB over the kill sound (KillMarker.SOUND_DB) at the same distance; the files are pressed
## for it (tools/make_kit_sounds.py), tools/rolecheck/call_loudness.py checks it as played
const CALL_DB: float = 0.0
## the own Q filled (a UI sound; it stays under the kill sound)
const READY_DB: float = -4.0
## M-10: the full banner only within this many metres (flat) of the Q's area centre
const NEAR_M: float = 30.0
## M-10: the small line of an own-crew call farther away
const NOTE_SECONDS: float = 2.0
const NOTE_FONT: int = 14
## The call sound in 3D: full level (CALL_DB, never above it) within this distance, -6 dB for each doubling after it
const CALL_UNIT_M: float = 20.0
const READY_SOUND := "res://assets/audio/kits/q_ready.ogg"

var player: BaseCharacter = null
var title: Label = null
var sub: Label = null
var left: float = 0.0
var note: Label = null
var note_left: float = 0.0
## The last call shown: {id, own, title, sub, sound} (the tests read it); calls counts them
var last: Dictionary = {}
var calls: int = 0
var ready_sounds: int = 0

static func install(hud: Node) -> MomentBanner:
	var b := MomentBanner.new()
	b.name = "MomentBanner"
	hud.add_child(b)
	return b

## A call was made (BigMoment._ready): show it on the banner of this tree, if there is one
static func announce(moment: BigMoment) -> void:
	var b := moment.get_tree().get_first_node_in_group(GROUP) as MomentBanner
	if b:
		b.hear(moment)

## M-10: what a viewer `metres` from the Q's area centre is shown: &"banner", &"note" (own crew, far) or &"none"
static func shown_as(own: bool, metres: float) -> StringName:
	if metres <= NEAR_M:
		return &"banner"
	return &"note" if own else &"none"

## The path of a Q's call sound: the bright version for the caller's crew, the dark one for the other
# ---- the ready glow on the crew row (RosterHeads, main's ruling M-2) -------------------------------------------

## The Q icon text ("BP", "PEP" ..) of a living unit of the player's own side whose Q is full; "" for everyone else.
## An enemy head never shows it. RosterHeads puts it in the unit's slot (`ready`).
static func ready_tag(unit: Node, player: Node) -> String:
	var u := unit as BaseCharacter
	var mine := player as BaseCharacter
	if u == null or mine == null or u.team != mine.team or u.health_component.is_dead:
		return ""
	var s := Roles.state(u)
	return str(s.role.moment.icon_text) if s != null and s.moment_ready() else ""

## Where the tag of a head centred at `c` stands (a test reads it)
static func tag_rect(c: Vector2, rad: float) -> Rect2:
	return Rect2(c.x - TAG_W * 0.5, c.y + rad, TAG_W, TAG_FONT + 1.0) # right under the head: the top banner ends 3 px lower

## The glow of one head of RosterHeads: a gold rim behind the head and the Q's icon text under it (whose Q and
## which Q at a glance: a head does not show its role)
static func draw_ready(heads: Control, c: Vector2, rad: float, tag: String) -> void:
	heads.draw_circle(c, rad + READY_RIM_PX, OWN)
	var r := tag_rect(c, rad)
	var font := heads.get_theme_default_font()
	var at := Vector2(r.position.x, r.position.y + TAG_FONT)
	heads.draw_string_outline(font, at, tag, HORIZONTAL_ALIGNMENT_CENTER, TAG_W, TAG_FONT, 4, INK)
	heads.draw_string(font, at, tag, HORIZONTAL_ALIGNMENT_CENTER, TAG_W, TAG_FONT, OWN)

static func sound_of(id: StringName, own: bool) -> String:
	return "%scall_%s_%s.ogg" % [BigMoment.SOUND_DIR, id, "own" if own else "foe"]

func _ready() -> void:
	add_to_group(GROUP)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_WIDE)
	title = _label(TITLE_FONT)
	sub = _label(SUB_FONT)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	note = _label(NOTE_FONT)
	note.add_theme_color_override("font_color", OWN)
	note.visible = false
	add_child(title)
	add_child(sub)
	add_child(note)
	visible = false
	_place()

func _label(font: int) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font)
	l.add_theme_constant_override("outline_size", 6)
	l.add_theme_color_override("font_outline_color", INK)
	return l

func _place() -> void:
	var view := get_viewport_rect().size
	var band := get_node_or_null(^"../TopBanner") as Control
	var top := (band.get_global_rect().end.y if band else view.y * 0.147) + BELOW_PX
	var font := title.get_theme_default_font()
	var tw := font.get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_FONT).x + 4.0
	var sw := font.get_string_size(sub.text, HORIZONTAL_ALIGNMENT_LEFT, -1, SUB_FONT).x + 4.0
	var x := (view.x - tw - GAP_PX - sw) * 0.5
	title.position = Vector2(x, top)
	title.size = Vector2(tw, TITLE_FONT + 8.0)
	sub.position = Vector2(x + tw + GAP_PX, top + (TITLE_FONT - SUB_FONT) * 0.5 + 3.0)
	sub.size = Vector2(sw, SUB_FONT + 6.0)
	note.position = note_rect(view).position
	note.size = note_rect(view).size

## Where the small line stands: right under the top banner, under the own crew's heads (blue is left): the inner
## quarter of the own half, so the line never runs into the minimap in the corner
func note_rect(view: Vector2) -> Rect2:
	var band := get_node_or_null(^"../TopBanner") as Control
	var y := band.get_global_rect().end.y + 2.0 if band else view.y * 0.08
	var right := is_instance_valid(player) and player.team == BaseCharacter.Team.RED
	return Rect2(view.x * 0.5 if right else view.x * 0.25, y, view.x * 0.25, NOTE_FONT + 6.0)

## A call was made at the record's place: the sound for everybody, the banner or the small line by distance (M-10)
func hear(m: BigMoment) -> void:
	var def: Dictionary = BigMoment.DEFS.get(m.id, {})
	if def.is_empty():
		return
	var viewer: BaseCharacter = player if is_instance_valid(player) else null
	var own := viewer == null or viewer.team == m.team
	var to := viewer.global_position - m.global_position if viewer else Vector3.ZERO
	var metres := Vector2(to.x, to.z).length()
	var how := shown_as(own, metres)
	calls += 1
	last = {"id": m.id, "own": own, "show": how, "metres": metres, "title": "", "sub": "", "note": "", "sound": sound_of(m.id, own), "sound_at": m.global_position}
	if how == &"banner":
		title.text = str(def.name) if own else "ENEMY " + str(def.name)
		sub.text = str(def.cue) if own else str(def.counter)
		title.add_theme_color_override("font_color", OWN if own else FOE)
		left = BANNER_SECONDS
		last.title = title.text
		last.sub = sub.text
	elif how == &"note":
		note.text = "%s: %s" % [m.by.character_name if is_instance_valid(m.by) else "Crew", def.name]
		note_left = NOTE_SECONDS
		note.visible = true
		last.note = note.text
	if left > 0.0 or note_left > 0.0:
		visible = true
		title.visible = left > 0.0
		sub.visible = left > 0.0
		if how == &"banner":
			title.modulate.a = 1.0
			sub.modulate.a = 1.0
		elif how == &"note":
			note.modulate.a = 1.0
		_place()
	_play_at(last.sound, m)

## The call sound, 3D, at the Q's place (it stays there when the record ends or moves with its user)
func _play_at(path: String, m: BigMoment) -> void:
	if not KitFx.draws() or not ResourceLoader.exists(path):
		return
	var voice := AudioStreamPlayer3D.new() # one a call: two calls close together both sound (a crew's two Qs)
	voice.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	voice.volume_db = CALL_DB
	voice.max_db = CALL_DB # never louder than the flat call
	voice.unit_size = CALL_UNIT_M
	voice.stream = load(path)
	m.get_parent().add_child(voice)
	voice.global_position = m.global_position
	voice.play()
	voice.finished.connect(voice.queue_free)

## The own Q filled: one sound (RoleLayer pulses the cell)
func ready_sound() -> void:
	ready_sounds += 1
	_play(READY_SOUND)

func _play(path: String) -> void:
	if not KitFx.draws() or not ResourceLoader.exists(path):
		return
	var voice := AudioStreamPlayer.new()
	voice.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	voice.volume_db = READY_DB
	voice.stream = load(path)
	add_child(voice)
	voice.play()
	voice.finished.connect(voice.queue_free)

func _process(delta: float) -> void:
	if left <= 0.0 and note_left <= 0.0:
		return
	if left > 0.0:
		left -= delta
		var a := clampf(left / 0.3, 0.0, 1.0) # the last 0.3 s fade
		title.modulate.a = a
		sub.modulate.a = a
		title.visible = left > 0.0
		sub.visible = left > 0.0
	if note_left > 0.0:
		note_left -= delta
		note.modulate.a = clampf(note_left / 0.3, 0.0, 1.0)
		note.visible = note_left > 0.0
	if left <= 0.0 and note_left <= 0.0:
		visible = false

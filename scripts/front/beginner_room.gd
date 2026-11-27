class_name BeginnerRoom
extends CanvasLayer
# The beginner room (GAME_DESIGN 11, "the first 10 minutes"): a first visit's first matches. Conquest on a Small-ring
# map, the player and 4 bot mates against 5 Deckhand bots, and 3 tips. It is a local bot match: it holds one human
# by definition, so it needs no server and cannot fail on a sleeping one. The player leaves it after the first win
# or the second match (FrontProfile.record; FrontMatch says it once).
#
# The crew should win about 2 of 3 first matches, never all (a too-easy start backfires): front_sims plays the room
# with an Easy-aim bot in the player's seat and holds the win share at 60-75 % and the first kill under 60 s (median).
# The two knobs are the mates' sheet (a blend of easy and normal) and the Deckhand sheet (easy, eased further away
# from normal: slower to react, wider aim, fewer head shots).
#
# One role: roles arrive with M4 (feature roles); the room offers its first role only (ROLE) once they exist.

const TIPS: Array[String] = [
	"Stand inside a flag's ring to take it for your crew.",
	"Hold two of the three flags and the Smugglers' tickets drain away.",
	"Hold right mouse to aim: your shots go tighter.",
]
const TIP_AIM_TOUCH: String = "Hold the aim button: your shots go tighter."
## Match seconds at which each tip appears, and for how long (the first one after the opening fly-in, StoryFlyIn)
const TIP_AT: Array[float] = [4.5, 12.5, 20.5]
const TIP_SECONDS: float = 7.0
## The role a first match offers once roles exist (M4)
const ROLE: String = "first"

const EASY: String = "res://data/bots/easy.tres"
const NORMAL: String = "res://data/bots/normal.tres"
## The mates: this far from easy (0) toward normal (1). Tuned with front_sims (see PROGRESS.md of feature front).
const MATE_BLEND: float = 0.0
## Deckhand: the easy sheet moved this far further from normal (0 = easy; 0.5 = half the easy-to-normal step the
## other way, e.g. reaction 0.45-0.70 s -> 0.59-0.89 s, aim error 0.55 -> 0.65). The bots lane's Deckhand tier
## replaces it when it lands. 0.08: win share 31 of 48 (0.65, 95 % interval 0.50-0.77); a logistic fit over
## ease 0, 0.08, 0.15 and 0.5 puts the band's middle (0.675) at 0.083.
const DECKHAND_EASE: float = 0.08
## Each side's start tickets in the beginner room (lane story: a first match's median length 7 min or less over 200
## seeds, tests/suites/story_sims.gd; fewer tickets, never a clock). 0: the map's own (MapDef.tickets).
const START_TICKETS: int = 100
## Newcomer grace (lane story, main's ruling 2026-11-27): enemy bots rank the human player behind their other
## targets (scripts/story/target_weight.gd) until the player's first kill or GRACE_SECONDS of match time, whichever
## is first. 1.0 = no grace. They still shoot a player who is the only enemy they notice, or who has hurt them.
const GRACE_WEIGHT: float = 0.0
const GRACE_SECONDS: float = 45.0
## No damage assist (main's ruling 2026-11-27): the 200-seed gate (tests/suites/story_sims.gd full=1 check=first, bar
## 160) gave 161 of 200 first kills within 45 s on target choice alone (median 22.7 s); 1.5x damage gave 183 of 200.
## The simpler game wins, and combat_feel's rule holds: no script writes a weapon's damage.

static var _enemy: BotDifficulty = null
static var _mates: BotDifficulty = null
static var _mate_blend: float = MATE_BLEND
static var _deckhand_ease: float = DECKHAND_EASE
static var _start_tickets: int = START_TICKETS
static var _grace_weight: float = GRACE_WEIGHT

## Other sheets for a tuning run (tests/suites/front_sims.gd, mate_blend= and deckhand_ease=)
static func tune(mate_blend: float, deckhand_ease: float = DECKHAND_EASE, start_tickets: int = START_TICKETS, grace_weight: float = GRACE_WEIGHT) -> void:
	_grace_weight = grace_weight
	_mate_blend = mate_blend
	_deckhand_ease = deckhand_ease
	_start_tickets = start_tickets
	_mates = null
	_enemy = null

var _gm: GameManager = null
var _label: Label = null
var _touch: TouchControls = null
## The unit under the newcomer grace (null: none, or it ended), and what ended it ("kill", "clock" or "")
var newcomer: BaseCharacter = null
var grace_ended_by: String = ""
var grace_ended_at: float = -1.0

## The enemy bots' sheet in the beginner room
static func enemy_sheet() -> BotDifficulty:
	if _enemy == null:
		_enemy = blend(load(EASY) as BotDifficulty, load(NORMAL) as BotDifficulty, -_deckhand_ease)
		_enemy.display_name = "Deckhand"
	return _enemy

## The player's bot mates' sheet in the beginner room
static func mate_sheet() -> BotDifficulty:
	if _mates == null:
		_mates = blend(load(EASY) as BotDifficulty, load(NORMAL) as BotDifficulty, _mate_blend)
		_mates.display_name = "Beginner crew"
	return _mates

## A sheet `t` of the way from `a` to `b` (numbers and vectors; whole numbers rounded). A negative `t` goes past `a`
## away from `b`; a number that is not negative in both stays so.
static func blend(a: BotDifficulty, b: BotDifficulty, t: float) -> BotDifficulty:
	var out := a.duplicate() as BotDifficulty
	for prop in out.get_property_list():
		if prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var x = a.get(prop.name)
		var y = b.get(prop.name)
		match typeof(x):
			TYPE_FLOAT:
				out.set(prop.name, maxf(lerpf(x, y, t), 0.0) if x >= 0.0 and y >= 0.0 else lerpf(x, y, t))
			TYPE_VECTOR2:
				out.set(prop.name, lerp(x, y, t))
			TYPE_INT:
				out.set(prop.name, roundi(lerpf(x, y, t)))
			TYPE_VECTOR2I:
				out.set(prop.name, Vector2i(roundi(lerpf(x.x, y.x, t)), roundi(lerpf(x.y, y.y, t))))
	return out

## Makes the match scene the beginner room (Main._ready, through FrontDoor.attach; before the units spawn)
static func install(main: Node) -> BeginnerRoom:
	var room := BeginnerRoom.new()
	room.name = "BeginnerRoom"
	room._gm = main.get_node("GameManager") as GameManager
	room._gm.squad_difficulty = mate_sheet()
	room._touch = main.get_node_or_null("TouchControls") as TouchControls
	main.add_child(room)
	room._deckhands.call_deferred() # after GameManager.start_match (deferred before us) spawned the units
	return room

func _ready() -> void:
	layer = 5
	_label = Label.new()
	_label.name = "BeginnerTips"
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.add_theme_font_size_override("font_size", 26)
	_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	_label.add_theme_constant_override("outline_size", 8)
	_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_label.custom_minimum_size = Vector2(760.0, 0.0)
	_label.position = Vector2(-380.0, 120.0)
	_label.visible = false
	add_child(_label)

func _deckhands() -> void:
	if _start_tickets > 0: # after GameManager.start_match set the map's tickets (lane story)
		_gm.starting_tickets = _start_tickets
		_gm.blue_tickets = _start_tickets
		_gm.red_tickets = _start_tickets
		_gm.tickets_updated.emit(_start_tickets, _start_tickets)
	for unit: BaseCharacter in _gm.scores:
		var brain := unit.get_node_or_null("BotBrain") as BotBrain
		if brain and unit.team == BaseCharacter.Team.RED:
			brain.difficulty = enemy_sheet()
		if unit is Player:
			grace_for(unit)
	_gm.unit_killed.connect(func(_victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void:
		if newcomer != null and killer == newcomer:
			_end_grace("kill"))

## Starts the newcomer grace for `unit` (the human player; a sim passes the bot that plays in the player's seat)
func grace_for(unit: BaseCharacter) -> void:
	if grace_ended_by != "" or _grace_weight >= 1.0 or _gm.match_time >= GRACE_SECONDS:
		return
	newcomer = unit
	TargetWeight.set_for(unit, _grace_weight)

func _end_grace(why: String) -> void:
	newcomer = null
	grace_ended_by = why
	grace_ended_at = _gm.match_time if is_instance_valid(_gm) else -1.0
	TargetWeight.clear()

func _exit_tree() -> void:
	TargetWeight.clear()

func _process(_delta: float) -> void:
	var t := _gm.match_time if is_instance_valid(_gm) else 0.0
	if newcomer != null and t >= GRACE_SECONDS:
		_end_grace("clock")
	var shown := -1
	for i in TIP_AT.size():
		if t >= TIP_AT[i] and t < TIP_AT[i] + TIP_SECONDS:
			shown = i
	_label.visible = shown >= 0
	if shown >= 0:
		_label.text = TIP_AIM_TOUCH if shown == 2 and _touch and _touch.active else TIPS[shown]

class_name EndVote
extends PanelContainer
# The one-tap question on Results (GAME_DESIGN.md 1.4 Test 1 and 16.2 fun_vote): "Best thing this match?" (The
# Commander / A fight / My crew / Nothing), and on one match in three "How fun was that?" 1-5. The questions, their
# options and how often each comes are data: data/stats/end_vote.tres (EndVoteSet of VoteQuestion).
# Optional and never in the way: it shows only while statistics are on (an answer that goes nowhere is not asked
# for), Play Again works the same with or without an answer, it takes no focus, it sits under the results panel,
# and one tap ends it. An option with a need shows only when the match met it: "The Commander" needs a commander
# line on screen in this match (Telemetry.note_commander_line()); the base game has none, so it is hidden there.

signal voted(question_id: String, option_id: String)

const SET_PATH := "res://data/stats/end_vote.tres"
## Gap between the bottom of the screen and the panel
const BOTTOM_GAP: float = 28.0
const BUTTON_SIZE := Vector2(96.0, 40.0)
const THANKS := "Thanks!"

var question: VoteQuestion = null
var buttons: Array[Button] = []
var thanks_label: Label = null
var answered: bool = false

## The questions, in the order they are tried
static func questions() -> Array[VoteQuestion]:
	var set := load(SET_PATH) as EndVoteSet
	return set.questions if set else ([] as Array[VoteQuestion])

static func question_ids() -> Array:
	return questions().map(func(q: VoteQuestion) -> String: return q.id)

static func option_ids(question_id: String) -> PackedStringArray:
	for q in questions():
		if q.id == question_id:
			return q.option_ids
	return PackedStringArray()

## The question for the device's match number `match_number` (null: none)
static func pick(match_number: int) -> VoteQuestion:
	for q in questions():
		if q.every_nth > 0 and match_number % q.every_nth == 0:
			return q
	return null

## The indices of the options that show, given what the match had (`met`: need -> bool)
static func shown_options(q: VoteQuestion, met: Dictionary) -> Array[int]:
	var out: Array[int] = []
	for i in q.option_ids.size():
		var need: String = q.option_needs[i] if i < q.option_needs.size() else ""
		if need == "" or bool(met.get(need, false)):
			out.append(i)
	return out

## Puts the question on the results screen, under its panel
static func create(screen: Control, q: VoteQuestion, met: Dictionary) -> EndVote:
	var vote := EndVote.new()
	vote.name = "EndVote"
	vote.question = q
	screen.add_child(vote)
	var rows := VBoxContainer.new()
	rows.alignment = BoxContainer.ALIGNMENT_CENTER
	vote.add_child(rows)
	var prompt := Label.new()
	prompt.name = "Prompt"
	prompt.text = q.prompt
	prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(prompt)
	var row := HBoxContainer.new()
	row.name = "Options"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	rows.add_child(row)
	for i in shown_options(q, met):
		var button := Button.new()
		button.name = "Option_" + q.option_ids[i]
		button.text = q.option_labels[i] if i < q.option_labels.size() else q.option_ids[i]
		button.custom_minimum_size = BUTTON_SIZE
		button.focus_mode = Control.FOCUS_NONE # never takes the keys from Play Again
		button.pressed.connect(vote.choose.bind(q.option_ids[i]))
		row.add_child(button)
		vote.buttons.append(button)
	vote.thanks_label = Label.new()
	vote.thanks_label.name = "Thanks"
	vote.thanks_label.text = THANKS
	vote.thanks_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vote.thanks_label.visible = false
	rows.add_child(vote.thanks_label)
	# bottom centre, growing up and to both sides from there
	vote.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	vote.grow_horizontal = Control.GROW_DIRECTION_BOTH
	vote.grow_vertical = Control.GROW_DIRECTION_BEGIN
	vote.offset_left = 0.0
	vote.offset_right = 0.0
	vote.offset_top = -BOTTOM_GAP
	vote.offset_bottom = -BOTTOM_GAP
	return vote

## One tap: the answer goes once, then the panel only says thanks
func choose(option_id: String) -> void:
	if answered:
		return
	answered = true
	for button in buttons:
		button.visible = false
	thanks_label.visible = true
	voted.emit(question.id, option_id)

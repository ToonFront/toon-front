class_name GameOverScreen
extends Control
# The end of the match: who won, the final tickets, the player's own sheet, and a way to play again.

const SFX_VICTORY: AudioStream = preload("res://assets/audio/victory.wav")
const SFX_DEFEAT: AudioStream = preload("res://assets/audio/defeat.wav")

var _match: GameManager = null

@onready var title_label: Label = $Panel/VBoxContainer/TitleLabel
@onready var subtitle_label: Label = $Panel/VBoxContainer/SubtitleLabel
@onready var stats_label: Label = $Panel/VBoxContainer/StatsLabel
@onready var play_again_button: Button = $Panel/VBoxContainer/PlayAgainButton

func _ready() -> void:
	# The match freezes behind this screen (tree paused); the screen itself must keep running
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	play_again_button.pressed.connect(_on_play_again_pressed)
	ShareClip.attach(self) # Save clip, Copy link, the shared link's page (lane shareclip, scripts/shareclip/)

func bind_match(game_manager: GameManager) -> void:
	_match = game_manager

func show_screen(winner_is_blue: bool) -> void:
	if Finale.defer(self, show_screen.bind(winner_is_blue)): # lane finale: held for the quiet beat
		return
	visible = true
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if Finale.of(self) == null: # lane finale: the finale owns the end music (it plays this sting at the reveal)
		_sting(winner_is_blue)
	if winner_is_blue:
		title_label.text = "VICTORY!"
		title_label.modulate = Color(0.35, 0.68, 1.0)
		subtitle_label.text = "The Marines hold %s!" % MapRegistry.active().display_name
	else:
		title_label.text = "DEFEAT"
		title_label.modulate = Color(1.0, 0.35, 0.3)
		subtitle_label.text = "The Smugglers have captured the shore."
	stats_label.text = _summary()

func _sting(winner_is_blue: bool) -> void:
	var sfx := AudioStreamPlayer.new()
	sfx.stream = SFX_VICTORY if winner_is_blue else SFX_DEFEAT
	sfx.bus = &"UI"
	sfx.finished.connect(sfx.queue_free)
	add_child(sfx)
	sfx.play()

func _summary() -> String:
	if _match == null:
		return ""
	var line := "Tickets  %d : %d   -   %d min %02d s" % [_match.blue_tickets, _match.red_tickets, int(_match.match_time) / 60, int(_match.match_time) % 60]
	for unit: BaseCharacter in _match.scores:
		if unit.is_player_controlled():
			var score: GameManager.Score = _match.scores[unit]
			line += "\nYou: %d kills, %d deaths, %d flags" % [score.kills, score.deaths, score.flags]
	return line

func _on_play_again_pressed() -> void:
	visible = false
	get_tree().paused = false
	MapRegistry.rotate() # the next match is on the next map of the rotation
	get_tree().reload_current_scene()

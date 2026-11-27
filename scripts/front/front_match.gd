class_name FrontMatch
extends Node
# The front door's part in a running match (FrontDoor.attach puts it in every player's match scene):
#   - counts the finished match in the player's FrontProfile; in the beginner room, graduation: the line on the
#     end-of-match screen, said once
#   - online: the pause menu's "Copy invite link" (the party link a friend opens) and, for a party's host, "All on one
#     side" (the room's rule: the humans against bots)

const GRADUATION_LINE: String = "You are ready for the real crews: next time, PLAY puts you in a match with other players."
const COPY_TEXT: String = "Copy invite link  (L)"
const COPIED_TEXT: String = "Link copied: send it to a friend"
## One press copies the party's link from inside a match, with no menu (feature party: the host's one tap)
const INVITE_KEY: Key = KEY_L
const FOUNDED_LINE: String = "PARTY LINK COPIED  -  paste it to a friend: they land on your side"
const COPIED_LINE: String = "PARTY LINK COPIED  -  paste it to a friend"

var beginner: bool = false
var _gm: GameManager = null
var _main: Node = null
var _copy: Button = null
var _one_side: Button = null
var _link: Label = null

static func attach(main: Node, in_beginner_room: bool) -> FrontMatch:
	var front := FrontMatch.new()
	front.name = "FrontMatch"
	front.beginner = in_beginner_room
	front._main = main
	front._gm = main.get_node("GameManager") as GameManager
	main.add_child(front)
	return front

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the pause menu and the end-of-match screen pause the tree
	_gm.match_ended.connect(_on_match_ended)
	if _gm.net_role == GameManager.NetRole.CLIENT:
		_add_party_rows()
		if FrontDoor.founded: # PLAY WITH A FRIEND copied the link at the door: say so once the match is on screen
			FrontDoor.founded = false
			_announce.call_deferred(FOUNDED_LINE)

func _on_match_ended(winner_is_blue: bool) -> void:
	var profile := FrontProfile.current()
	var won := winner_is_blue
	var player := _own_unit()
	if player:
		won = (player.team == BaseCharacter.Team.BLUE) == winner_is_blue
	var graduates := profile.record(beginner, won)
	if beginner and profile.graduated:
		FrontDoor.room = "" # the next match is not the beginner room
	if graduates and not profile.graduation_said:
		profile.graduation_said = true
		profile.save()
		_say(GRADUATION_LINE)

func _own_unit() -> BaseCharacter:
	for unit: BaseCharacter in _gm.scores:
		if unit is Player:
			return unit
	return null

# One line on the end-of-match screen, above its button
func _say(text: String) -> void:
	var rows := _main.get_node_or_null("GameOverScreen/Panel/VBoxContainer") as Container
	if rows == null:
		return
	var line := Label.new()
	line.name = "GraduationLine"
	line.text = text
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.modulate = Color(1.0, 0.86, 0.45)
	rows.add_child(line)
	var button := rows.get_node_or_null("PlayAgainButton")
	if button:
		rows.move_child(line, button.get_index())

# ---- online: the party rows of the pause menu ---------------------------------------------------

func _add_party_rows() -> void:
	var rows := _main.get_node_or_null("PauseMenu/Root/Panel/Rows") as Container
	if rows == null:
		return
	var at := rows.get_node_or_null("RestartButton")
	_copy = Button.new()
	_copy.name = "InviteButton"
	_copy.text = COPY_TEXT
	_copy.process_mode = Node.PROCESS_MODE_ALWAYS
	_copy.pressed.connect(copy_link)
	_one_side = Button.new()
	_one_side.name = "OneSideButton"
	_one_side.process_mode = Node.PROCESS_MODE_ALWAYS
	_one_side.pressed.connect(func() -> void: FrontNet.ask_one_side(get_tree(), not FrontNet.party.get("one_side", false)))
	_link = Label.new()
	_link.name = "InviteLink"
	_link.add_theme_font_size_override("font_size", 13)
	_link.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	for node: Control in [_copy, _link, _one_side]:
		rows.add_child(node)
		if at:
			rows.move_child(node, at.get_index())

## Copies the party's link (also the Results screen's Party button, when the integrator wires it)
func copy_link() -> bool:
	if FrontConfig.copy_invite(str(FrontNet.party.get("code", ""))) == "":
		return false
	if _copy:
		_copy.text = COPIED_TEXT
	return true

## The invite key: the link, in one press, while the match runs
func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.physical_keycode == INVITE_KEY and _gm.net_role == GameManager.NetRole.CLIENT and copy_link():
		_announce(COPIED_LINE)

func _announce(text: String) -> void:
	var hud := _main.get_node_or_null("HUD")
	if hud and hud.has_method("announce"):
		hud.announce(text, Color(1.0, 0.97, 0.9), 4.0)

func _process(_delta: float) -> void:
	if _copy == null:
		return
	var party := FrontNet.party
	var code := str(party.get("code", ""))
	_copy.visible = code != ""
	_link.visible = code != ""
	_link.text = StreamerMode.link_text(FrontConfig.invite_link(code)) if code != "" else "" # streamer mode: no code (S5)
	_one_side.visible = party.get("host", false)
	_one_side.text = "All on one side: %s%s" % ["on" if party.get("one_side", false) else "off",
		"  (only when everyone here is in your party)" if party.get("refused", false) else ""]

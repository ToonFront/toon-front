class_name PerkBar
extends Control
# The crew's level on screen (GAME_DESIGN 6): the team XP bar above the health block, the two crews' levels, and,
# when the player has a pick to make, its own two cards (lane perkpick: card 1 general, card 2 for its role) with a
# one-tap pick (a tap or a click on a card, or the keys 3 and 4) and the clock of the timeout. Its own node under the HUD; it reads TeamLevels and asks it to pick, nothing else.

const CARD_KEYS: Array[Key] = [KEY_3, KEY_4]
const ACTIONS: Array[StringName] = [&"perk_pick_1", &"perk_pick_2"]
## The crew block: above the HUD's health block (BottomLeft, 28..300 px from the left, 92..24 px from the bottom)
const CREW_RECT := Rect2(28.0, -164.0, 272.0, 36.0) # position from the bottom-left corner, size (above the squad line at -120..-96: intfix4)
## The cards: centred, above the ability block (BottomCenter, 76..24 px from the bottom)
const CARDS_SIZE := Vector2(600.0, 112.0)
const CARD_MIN := Vector2(290.0, 64.0)
const CARDS_BOTTOM_GAP: float = 96.0
const DIM := Color(0.85, 0.87, 0.9)

var team: int = BaseCharacter.Team.BLUE
## The player's own unit: its offer is the one shown, its tap its own pick
var me: BaseCharacter = null
var crew_label := Label.new()
var foe_label := Label.new()
var bar := ProgressBar.new()
var cards_box := VBoxContainer.new()
var cards_title := Label.new()
var cards: Array[Button] = []
var clock := ProgressBar.new()

var _levels: TeamLevels = null

static func create(levels: TeamLevels, gm: GameManager) -> PerkBar:
	var node := PerkBar.new()
	node.name = "PerkBar"
	node._levels = levels
	gm.player_spawned.connect(func(p: Player) -> void:
		node.team = p.team
		node.me = p)
	return node

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in ACTIONS.size():
		if not InputMap.has_action(ACTIONS[i]):
			InputMap.add_action(ACTIONS[i])
			var key := InputEventKey.new()
			key.physical_keycode = CARD_KEYS[i]
			InputMap.action_add_event(ACTIONS[i], key)
	var crew := Control.new()
	crew.name = "Crew"
	crew.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crew.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	crew.position = Vector2.ZERO
	crew.offset_left = CREW_RECT.position.x
	crew.offset_right = CREW_RECT.position.x + CREW_RECT.size.x
	crew.offset_top = CREW_RECT.position.y
	crew.offset_bottom = CREW_RECT.position.y + CREW_RECT.size.y
	add_child(crew)
	crew_label.position = Vector2(0, 10) # drawn on the bar: one gauge (lane calmhud)
	crew_label.size = Vector2(CREW_RECT.size.x, 26)
	crew_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crew_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	crew_label.add_theme_font_size_override("font_size", 14)
	foe_label.visible = false
	foe_label.position = Vector2(CREW_RECT.size.x - 110.0, 0)
	foe_label.size = Vector2(110.0, 18.0)
	foe_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	foe_label.add_theme_font_size_override("font_size", 12)
	foe_label.add_theme_color_override("font_color", DIM)
	bar.position = Vector2(0, 10)
	bar.size = Vector2(CREW_RECT.size.x, 26)
	bar.max_value = 1.0
	bar.step = 0.0
	bar.show_percentage = false
	for c: Control in [bar, crew_label, foe_label]: # the bar first: the words draw over it
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		crew.add_child(c)

	add_to_group(&"perk_bar") # CampRoleMenu hides its hint under the open cards
	cards_box.name = "Cards"
	cards_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	cards_box.offset_left = -CARDS_SIZE.x / 2.0
	cards_box.offset_right = CARDS_SIZE.x / 2.0
	cards_box.offset_top = -CARDS_BOTTOM_GAP - CARDS_SIZE.y
	cards_box.offset_bottom = -CARDS_BOTTOM_GAP
	cards_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(cards_box)
	cards_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cards_title.add_theme_font_size_override("font_size", 14)
	cards_box.add_child(cards_title)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cards_box.add_child(row)
	for i in 2:
		var card := Button.new()
		card.name = "Card%d" % (i + 1)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.focus_mode = Control.FOCUS_NONE # the keys 3 and 4 pick; the space bar must stay a jump
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		card.custom_minimum_size = CARD_MIN # (an autowrapped button needs its width up front, or it grows tall)
		card.add_theme_font_size_override("font_size", 14)
		card.pressed.connect(tap.bind(i))
		row.add_child(card)
		cards.append(card)
	clock.custom_minimum_size = Vector2(0, 6)
	clock.max_value = 1.0
	clock.step = 0.0
	clock.show_percentage = false
	clock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cards_box.add_child(clock)
	cards_box.visible = false
	if _levels:
		_levels.offer_made.connect(_on_offer)
		_levels.perk_picked.connect(func(unit: BaseCharacter, _perk: PerkDef, _by_timeout: bool) -> void:
			if unit == me:
				cards_box.visible = false)
	refresh()

## The rectangle of the crew block on the canvas (the layout check reads it)
func crew_rect() -> Rect2:
	return (get_node("Crew") as Control).get_global_rect()

func cards_rect() -> Rect2:
	return cards_box.get_global_rect()

## A tap on card `i` (or its key): the player's own pick
func tap(i: int) -> bool:
	if _levels == null or not cards_box.visible or not is_instance_valid(me):
		return false
	return _levels.pick_card(me, i)

func _unhandled_input(event: InputEvent) -> void:
	if not cards_box.visible or not event.is_pressed() or event.is_echo():
		return
	for i in ACTIONS.size():
		if event.is_action(ACTIONS[i]) and tap(i):
			get_viewport().set_input_as_handled()
			return

## The tag a card shows: whether it is for any role or for the player's own role
static func pool_tag(perk: PerkDef) -> String:
	if perk.pool == PerkDef.Pool.ROLE:
		var role := Roles.def(perk.role)
		return "%s ONLY" % (role.display_name.to_upper() if role else String(perk.role).to_upper())
	return "ANY ROLE"

func _on_offer(unit: BaseCharacter, for_level: int, offer: Array, human: bool) -> void:
	if unit != me or not human:
		return
	cards_title.text = "CREW LEVEL %d  -  PICK ONE" % for_level
	var suggested := _levels.default_card(unit)
	for i in cards.size():
		var perk: PerkDef = offer[i] if i < offer.size() else null
		cards[i].visible = perk != null
		if perk:
			cards[i].text = "[%d] %s%s\n%s: %s" % [i + 3, perk.display_name, "  (default)" if perk == suggested else "", pool_tag(perk), perk.text(Roles.of(unit))]
	cards_box.visible = true

func refresh() -> void:
	if _levels == null or _levels._match == null:
		return
	var mine: int = _levels.level[team]
	var theirs: int = _levels.level[1 - team]
	crew_label.text = "Crew level %d%s   Them %d" % [mine, " (top)" if mine >= TeamLevels.MAX_LEVEL else "", theirs] # on the bar, in words (lane calmhud)
	foe_label.text = "Them level %d" % theirs # kept for readers; hidden, the crew line says it
	bar.value = _levels.bar_fill(team)
	if cards_box.visible:
		clock.value = clampf((_levels.offer_deadline[team] - _levels._match.match_time) / TeamLevels.PICK_TIMEOUT_S, 0.0, 1.0)

func _process(_delta: float) -> void:
	refresh()

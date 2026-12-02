class_name RoleRow
extends Control
# The role row of the death screen (GAME_DESIGN 11, the deploy screen: role, kit, spawn point at every respawn; M4
# builds the role part). While the player is down it shows the four roles, the one the next life brings marked.
# Change it with the move keys (A / D by default, the player's own binding if moved) or a tap on a card; the next
# respawn brings that role (RoleState.next_role). The kit (M5) and the spawn point join this row later.
# D20 (GAME_DESIGN 5, what a player sees): each card shows its role's home range (RoleCombat "home") as a bar on one
# scale, 0 to the farthest edge of any role, with its metres; under the cards a line names who took the player down,
# their role and the distance ("Lookout, 38 m"). Online too: the client's match emits the same unit_killed.

const CARD_SIZE := Vector2(168.0, 84.0)
## On the death screen (DeathLayout) the cards are wide and low: a row along the bottom edge
const WIDE_CARD := Vector2(270.0, 84.0)
const ROW_INSET: float = 22.0 # the title's height over the wide cards
const GAP: float = 10.0
## Below the "Down. Back in the fight in N" line in the middle of the screen
const TOP: float = 46.0
const CAMP_TOP: float = -134.0
## The range bar's track: its width, the band's height, the track's height
const BAR_SIZE := Vector2(96.0, 8.0)
const TRACK_H: float = 2.0

var player: Player = null
var cards: Array[PanelContainer] = []
var title: Label = null
## "Their kit: Lookout, 38 m" while the player is down (empty for a fall or no killer); the death screen's owner
## seats it in the kill card (DeathLayout)
var killer_line: Label = null
var _match: GameManager = null
## A mode holds the row open while the player is up (escort: the role_menu action in its camp during the setup)
var held_open: bool = false
## Conquest's camp (CampRoleMenu): the marked card while the row chooses, else -1
var mark: int = -1
var _low: bool = false # in the bottom row (place)
var _styles: Array[StyleBoxFlat] = [] # [picked, other]

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var count := Roles.ORDER.size()
	for picked: bool in [true, false]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color(Minimap.FRAME_COLOR, 0.78) # small text over sand
		style.border_color = Minimap.ORDER_COLOR if picked else Minimap.EDGE_COLOR
		style.set_border_width_all(3 if picked else 1)
		style.set_corner_radius_all(6)
		style.set_content_margin_all(6.0)
		_styles.append(style)
	title = Label.new()
	title.add_theme_font_size_override("font_size", 16)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(title)
	for i in count:
		var role := Roles.def(Roles.ORDER[i])
		var card := PanelContainer.new()
		card.name = "Card_%s" % role.id
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.gui_input.connect(_on_card_input.bind(i))
		var lines := VBoxContainer.new()
		lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lines.add_theme_constant_override("separation", 1)
		for text_size: Array in [[role.display_name, 18], ["%s: %s" % [role.tool_name, role.tool_hint], 12], [role.job, 12]]:
			var label := Label.new()
			label.text = text_size[0]
			label.add_theme_font_size_override("font_size", text_size[1])
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			if text_size[1] == 18: # the name and the range bar share a line where they fit (the wide cards)
				var head := HFlowContainer.new()
				head.mouse_filter = Control.MOUSE_FILTER_IGNORE
				head.add_theme_constant_override("h_separation", 10)
				head.add_theme_constant_override("v_separation", 0)
				label.custom_minimum_size.x = 76.0
				head.add_child(label)
				head.add_child(_range_bar(RoleCombat.of(role.id).get("home", Vector2.ZERO)))
				lines.add_child(head)
			else:
				label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				label.custom_minimum_size = Vector2(CARD_SIZE.x - 26.0, 0.0) # before it is in a box: a hidden box never sorts, and a label of no width wraps at each letter
				label.set_meta(&"wraps", true)
				label.set_meta(&"px", int(text_size[1]))
				lines.add_child(label)
		card.add_child(lines)
		add_child(card)
		cards.append(card)
	_resize(CARD_SIZE)
	killer_line = title.duplicate() as Label
	killer_line.name = "KillerLine"
	add_child(killer_line)
	visible = false

## The death screen's slot: `low`, the wide cards in a row whose top is at `y` (from the canvas's top); else the row's
## place in the middle of the screen (touch, and a row held open while the player is up)
func place(low: bool, y: float) -> void:
	var view := get_viewport_rect().size
	if low != _low:
		_low = low
		_resize(WIDE_CARD if low else CARD_SIZE)
	if low:
		offset_top = y - view.y * 0.5
		offset_bottom = offset_top + ROW_INSET + WIDE_CARD.y

func _resize(card_size: Vector2) -> void:
	var width := cards.size() * card_size.x + (cards.size() - 1) * GAP
	# centred under the middle of the screen: anchors at the centre, offsets round it
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 0.5
	anchor_bottom = 0.5
	offset_left = -width * 0.5
	offset_right = width * 0.5
	offset_top = TOP
	offset_bottom = TOP + card_size.y + 30.0
	title.size = Vector2(width, 24.0)
	for i in cards.size():
		for label: Label in cards[i].find_children("*", "Label", true, false):
			if label.has_meta(&"wraps"):
				label.add_theme_font_size_override("font_size", label.get_meta(&"px") + (2 if _low else 0)) # the wide cards have room
				label.custom_minimum_size = Vector2(card_size.x - 26.0, 0.0) # inside the card's margins and border
				label.size = label.custom_minimum_size
		cards[i].position = Vector2(i * (card_size.x + GAP), ROW_INSET if _low else 28.0)
		cards[i].custom_minimum_size = card_size
		cards[i].size = card_size

## A role's home band on the common scale: a thin track, the band on it, and the metres ("0-10 m")
func _range_bar(home: Vector2) -> Control:
	var far := 0.0
	for row: Dictionary in RoleCombat.TABLE.values():
		far = maxf(far, row.home.y)
	var bar := HBoxContainer.new()
	bar.name = "RangeBar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var track := Control.new()
	track.custom_minimum_size = BAR_SIZE
	track.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for part: Array in [["Track", 0.0, far, TRACK_H, Minimap.EDGE_COLOR], ["Fill", home.x, home.y, BAR_SIZE.y, Minimap.ORDER_COLOR]]:
		var rect := ColorRect.new()
		rect.name = part[0]
		rect.color = part[4]
		rect.position = Vector2(BAR_SIZE.x * part[1] / far, (BAR_SIZE.y - part[3]) * 0.5)
		rect.size = Vector2(BAR_SIZE.x * (part[2] - part[1]) / far, part[3])
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		track.add_child(rect)
	bar.add_child(track)
	var metres := Label.new()
	metres.name = "Metres"
	metres.text = "%d-%d m" % [home.x, home.y]
	metres.add_theme_font_size_override("font_size", 12)
	metres.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(metres)
	return bar

func bind(unit: Player, game_manager: GameManager) -> void:
	player = unit
	_match = game_manager
	if game_manager and not game_manager.unit_killed.is_connected(_on_unit_killed):
		game_manager.unit_killed.connect(_on_unit_killed)

## The player is down: name the killer, its role and how far off it was (at the moment of the kill)
func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, _headshot: bool) -> void:
	if victim != player or killer_line == null:
		return
	killer_line.text = ""
	if killer == null or killer == victim or not is_instance_valid(killer):
		return
	var metres := roundi(victim.global_position.distance_to(killer.global_position))
	var role := Roles.of(killer)
	killer_line.text = "Their kit: %s, %d m" % [role.display_name, metres] if role else "From %d m" % metres # their name is the headline's (P9)

## The role the next life brings (the picked one, else the one held now)
func next_role() -> RoleDef:
	var state := Roles.state(player) if is_instance_valid(player) else null
	if state == null:
		return null
	return state.next_role if state.next_role else state.role

## The camp's choosing: A / D move `mark` only, and the row sits above the commander's radio card
func choose(on: bool) -> void:
	mark = Roles.ORDER.find(Roles.of(player).id) if on and is_instance_valid(player) else -1
	if _low:
		return
	offset_top = CAMP_TOP if on else TOP
	offset_bottom = offset_top + CARD_SIZE.y + 30.0

## Picks role `index` (Roles.ORDER) for the next life, or, up in conquest's own camp, for now (RoleCamp)
func pick(index: int) -> void:
	var state := Roles.state(player) if is_instance_valid(player) else null
	if state == null:
		return
	var role := Roles.def(Roles.ORDER[wrapi(index, 0, Roles.ORDER.size())])
	state.next_role = null if role == state.role else role
	RoleLayer.player_choice = role.id
	RoleNet.send_pick(get_tree(), role) # online: the server gives the role (nothing offline)
	if role != state.role and RoleCamp.allowed(player):
		if _match.net_role == GameManager.NetRole.OFFLINE:
			RoleCamp.take(player, role)
		else:
			state.respec_wait = RoleCamp.WAIT_S + RoleCamp.NET_SLACK_S # asked: the server's word comes
	_paint()

func _process(_delta: float) -> void:
	var down := is_instance_valid(player) and (player.health_component.is_dead or held_open) and _match != null and not _match.is_game_over
	if visible != down:
		visible = down
	if visible:
		_paint()

func _input(event: InputEvent) -> void:
	if not visible or event.is_echo() or not event.is_pressed():
		return
	if mark >= 0:
		var step := int(event.is_action_pressed(&"move_right")) - int(event.is_action_pressed(&"move_left"))
		if step != 0:
			mark = wrapi(mark + step, 0, cards.size())
			_paint()
		return
	var now := Roles.ORDER.find(next_role().id) if next_role() else 0
	if event.is_action_pressed(&"move_left"):
		pick(now - 1)
	elif event.is_action_pressed(&"move_right"):
		pick(now + 1)

func _on_card_input(event: InputEvent, index: int) -> void:
	var pressed := (event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT) \
		or (event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed)
	if pressed:
		pick(index)
		if mark >= 0:
			held_open = false # the camp's menu shuts with it

func _paint() -> void:
	var role := Roles.def(Roles.ORDER[mark]) if mark >= 0 else next_role()
	for i in cards.size():
		cards[i].add_theme_stylebox_override("panel", _styles[0] if role and Roles.ORDER[i] == role.id else _styles[1])
	var keys := "%s / %s" % [AccessInput.label_of(AccessInput.binding_of(&"move_left")), AccessInput.label_of(AccessInput.binding_of(&"move_right"))]
	var up := is_instance_valid(player) and not player.health_component.is_dead
	if mark >= 0:
		title.text = "Change role: %s   (%s, %s to take)" % [role.display_name, keys, AccessInput.label_of(AccessInput.binding_of(EscortRoleMenu.ACTION))]
		return
	title.text = "%s: %s   (%s or tap to change)" % ["Role" if up else "Next life", role.display_name if role else "-", keys]

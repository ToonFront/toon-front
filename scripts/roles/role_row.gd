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
const GAP: float = 10.0
## Below the "Down. Back in the fight in N" line in the middle of the screen
const TOP: float = 46.0
## The range bar's track: its width, the band's height, the track's height
const BAR_SIZE := Vector2(96.0, 8.0)
const TRACK_H: float = 2.0

var player: Player = null
var cards: Array[PanelContainer] = []
var title: Label = null
## "Taken down by Pat: Lookout, 38 m" while the player is down (empty for a fall or no killer)
var killer_line: Label = null
var _match: GameManager = null
## A mode holds the row open while the player is up (escort: the role_menu action in its camp during the setup)
var held_open: bool = false
var _styles: Array[StyleBoxFlat] = [] # [picked, other]

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var count := Roles.ORDER.size()
	var width := count * CARD_SIZE.x + (count - 1) * GAP
	# centred under the middle of the screen: anchors at the centre, offsets round it
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 0.5
	anchor_bottom = 0.5
	offset_left = -width * 0.5
	offset_right = width * 0.5
	offset_top = TOP
	offset_bottom = TOP + CARD_SIZE.y + 30.0
	for picked: bool in [true, false]:
		var style := StyleBoxFlat.new()
		style.bg_color = Minimap.FRAME_COLOR
		style.border_color = Minimap.ORDER_COLOR if picked else Minimap.EDGE_COLOR
		style.set_border_width_all(3 if picked else 1)
		style.set_corner_radius_all(6)
		style.set_content_margin_all(6.0)
		_styles.append(style)
	title = Label.new()
	title.add_theme_font_size_override("font_size", 16)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.size = Vector2(width, 24.0)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(title)
	for i in count:
		var role := Roles.def(Roles.ORDER[i])
		var card := PanelContainer.new()
		card.name = "Card_%s" % role.id
		card.position = Vector2(i * (CARD_SIZE.x + GAP), 28.0)
		card.size = CARD_SIZE
		card.custom_minimum_size = CARD_SIZE
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.gui_input.connect(_on_card_input.bind(i))
		var lines := VBoxContainer.new()
		lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for text_size: Array in [[role.display_name, 18], ["%s: %s" % [role.tool_name, role.tool_hint], 12], [role.job, 12]]:
			var label := Label.new()
			label.text = text_size[0]
			label.add_theme_font_size_override("font_size", text_size[1])
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.custom_minimum_size = Vector2(CARD_SIZE.x - 26.0, 0.0) # inside the card's margins and border
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			lines.add_child(label)
		lines.add_child(_range_bar(RoleCombat.of(role.id).get("home", Vector2.ZERO)))
		card.add_child(lines)
		add_child(card)
		cards.append(card)
	killer_line = title.duplicate() as Label
	killer_line.name = "KillerLine"
	add_child(killer_line)
	visible = false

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
	killer_line.text = "Taken down by %s: %s, %d m" % [killer.character_name, role.display_name, metres] if role \
		else "Taken down by %s, %d m" % [killer.character_name, metres]

## The role the next life brings (the picked one, else the one held now)
func next_role() -> RoleDef:
	var state := Roles.state(player) if is_instance_valid(player) else null
	if state == null:
		return null
	return state.next_role if state.next_role else state.role

## Picks role `index` (Roles.ORDER) for the next life
func pick(index: int) -> void:
	var state := Roles.state(player) if is_instance_valid(player) else null
	if state == null:
		return
	var role := Roles.def(Roles.ORDER[wrapi(index, 0, Roles.ORDER.size())])
	state.next_role = null if role == state.role else role
	RoleLayer.player_choice = role.id
	RoleNet.send_pick(get_tree(), role) # online: the server gives the role (nothing offline)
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

func _paint() -> void:
	var role := next_role()
	for i in cards.size():
		cards[i].add_theme_stylebox_override("panel", _styles[0] if role and Roles.ORDER[i] == role.id else _styles[1])
	var keys := "%s / %s" % [AccessInput.label_of(AccessInput.binding_of(&"move_left")), AccessInput.label_of(AccessInput.binding_of(&"move_right"))]
	var up := is_instance_valid(player) and not player.health_component.is_dead
	title.text = "%s: %s   (%s or tap to change)" % ["Role" if up else "Next life", role.display_name if role else "-", keys]
	killer_line.visible = not up
	var bottom := 0.0
	for card in cards:
		bottom = maxf(bottom, card.position.y + card.size.y)
	killer_line.position.y = bottom + 6.0

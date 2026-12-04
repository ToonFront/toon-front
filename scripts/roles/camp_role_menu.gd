class_name CampRoleMenu
extends EscortRoleMenu
# The same menu (EscortRoleMenu: the key, the held move keys, closing by itself) in conquest's own camp, by RoleCamp's
# rule. The mark differs (P14): A / D move it, the role_menu key takes it, so looking through the roles spends nothing.
# A hint line says the key, or the seconds until the next change. Desktop: no touch button.

const HINT_TOP: float = -106.0 # from the bottom: over the role tools, under the radio card (the middle belongs to the KO star)
var hint: Label = null

static func on(hud_node: HUD) -> CampRoleMenu:
	var menu := CampRoleMenu.new()
	menu.name = "CampRoleMenu"
	menu.hud = hud_node
	return menu

func _ready() -> void:
	super()
	hint = Label.new()
	hint.name = "CampRoleHint"
	hint.add_theme_font_size_override("font_size", 16)
	hint.add_theme_constant_override("outline_size", 4)
	hint.add_theme_color_override("font_outline_color", Color.BLACK)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hint.grow_horizontal = Control.GROW_DIRECTION_BOTH
	hint.offset_top = HINT_TOP
	hint.offset_bottom = HINT_TOP + 24.0
	hint.visible = false
	hud.add_child(hint)

func _make_button() -> void:
	pass

func allowed() -> bool:
	var p := player()
	return p != null and RoleCamp.allowed(p)

func set_open(on_now: bool) -> void:
	super(on_now)
	var row := role_row()
	if row:
		row.choose(open)
	for words in hud.get_parent().find_children("*", "ToolWords", true, false):
		(words as ToolWords).keep_clear = row if open else null

## The second press takes the mark (an unmoved mark is the held role: nothing changes) and shuts the row
func toggle() -> void:
	var row := role_row()
	if open and row and row.mark >= 0 and Roles.ORDER[row.mark] != Roles.of(player()).id:
		var index := row.mark
		set_open(false)
		row.pick(index)
	else:
		super()

func _physics_process(delta: float) -> void:
	var row := role_row()
	if open and row and not row.held_open: # a card's click took a role
		set_open(false)
	super(delta)
	var p := player()
	var show := p != null and not open and not (p.touch != null and p.touch.active) and RoleCamp.here(p)
	hint.visible = show and not _cards_open() # the pick cards and their clock bar sit over the hint's line
	if show:
		var wait := Roles.state(p).respec_wait
		hint.text = "[%s] Change role%s" % [AccessInput.label_of(AccessInput.binding_of(ACTION)), " in %d s" % ceili(wait) if wait > 0.0 else ""]

func _cards_open() -> bool:
	for bar: Node in get_tree().get_nodes_in_group(&"perk_bar"):
		var box: Control = bar.get("cards_box")
		if box != null and box.visible:
			return true
	return false

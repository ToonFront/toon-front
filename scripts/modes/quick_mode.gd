class_name QuickMode
extends MatchMode
# What the two Quick modes share (GAME_DESIGN 10: short rounds of 3-5 min on an Arena). A unit always comes back at
# its camp, after a shorter wait than conquest's, and the HUD shows the time left. At TIME_CAP the side with more
# tickets wins: the other side's last tickets go, so every reader of the match (the HUD, the game-over screen, the
# server's snapshot) sees an ordinary end. Level tickets play on in sudden death until one side loses one more.
# A client runs no rules: the server's snapshots carry the tickets and the end.

const TIME_CAP: float = 300.0
## 8.5 s dead in a 4-minute round is too long out of it (conquest's is tuned for 7-9 minutes on a larger ring)
const RESPAWN_DELAY: float = 5.0

var sudden_death: bool = false
var _clock: Label = null
var _shown_second: int = -1

func respawn_delay() -> float:
	return RESPAWN_DELAY

func spawns_on_flags() -> bool:
	return false

func time_cap() -> float:
	return TIME_CAP

func in_sudden_death() -> bool:
	return sudden_death

func setup() -> void:
	var hud := gm.get_parent().get_node_or_null("HUD") as HUD if gm.get_parent() else null
	if hud:
		dress_hud(hud)

## The HUD for this mode: its rules in the opening line, the clock under the tickets
func dress_hud(hud: HUD) -> void:
	hud.announce("%s  -  %s" % [MapRegistry.active().display_name.to_upper(), rules_line()], Color(1.0, 0.97, 0.9), 5.0)
	# the bars are full at this mode's tickets (HUD.bind_match sized them by the map's, before the mode was known)
	hud.blue_progress_bar.max_value = tickets(MapRegistry.active())
	hud.red_progress_bar.max_value = tickets(MapRegistry.active())
	var banner := hud.get_node_or_null("TopBanner") as Control
	if banner == null:
		return
	_clock = Label.new()
	_clock.name = "QuickClock"
	_clock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_clock.add_theme_font_size_override("font_size", 18)
	_clock.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_clock.offset_left = -60.0
	_clock.offset_right = 60.0
	_clock.offset_top = 48.0
	_clock.offset_bottom = 70.0
	banner.add_child(_clock)
	_show_clock()

## One line: how this mode is won
func rules_line() -> String:
	return ""

func _physics_process(delta: float) -> void:
	if gm == null or gm.is_game_over:
		return
	if gm.net_role != GameManager.NetRole.CLIENT:
		rules(delta)
		_check_clock()
	_show_clock()

## The mode's own rules, each physics frame of a match that is not over (offline and on a server)
func rules(_delta: float) -> void:
	pass

func _check_clock() -> void:
	if gm.is_game_over or gm.match_time < TIME_CAP:
		return
	if gm.blue_tickets == gm.red_tickets:
		sudden_death = true
		return
	if gm.blue_tickets > gm.red_tickets:
		gm.red_tickets = 0
	else:
		gm.blue_tickets = 0
	gm.tickets_updated.emit(gm.blue_tickets, gm.red_tickets)
	gm.check_game_over()

func _show_clock() -> void:
	if _clock == null:
		return
	var left := maxi(0, ceili(TIME_CAP - gm.match_time))
	if left == _shown_second and not sudden_death:
		return
	_shown_second = left
	_clock.text = "SUDDEN DEATH" if sudden_death or (left == 0 and gm.match_time >= TIME_CAP) else "%d:%02d" % [left / 60, left % 60]

class_name HUD
extends CanvasLayer
# The in-match display. It is told things by signal (bind_match, bind_player) and reads only what moves
# every frame from the player it is bound to (cooldowns, the cone of fire, the respawn clock).
# It never changes the game.

const SFX_HIT_TICK: AudioStream = preload("res://assets/audio/hit_tick.wav")
const SFX_HIT_PING: AudioStream = preload("res://assets/audio/hit_ping.wav")
const SFX_KILL: AudioStream = preload("res://assets/audio/kill_confirm.wav")
const SFX_CAPTURE: AudioStream = preload("res://assets/audio/capture.wav")
const SFX_FLAG_LOST: AudioStream = preload("res://assets/audio/flag_lost.wav")
const SFX_RESPAWN: AudioStream = preload("res://assets/audio/respawn.wav")

const ANNOUNCE_SECONDS: float = 3.5
## The opening line names the map being played (MapRegistry), then says what to do
static func intro_text() -> String:
	return "%s  -  hold the flags, drain their tickets" % MapRegistry.active().display_name.to_upper()
## The HUD's one type family (lane calmhud): every Control the HUD holds, and every one added to it later, draws with it
const HUD_THEME: Theme = preload("res://data/ui/hud_theme.tres")
## Lane fuse: the score sheet and the kill feed set callsigns, and Comfortaa is wide: the same face 1 px tighter a
## glyph, so the widest callsign keeps 14 px on the sheet and a two-callsign feed row stays right of the top banner
const NAMES_THEME: Theme = preload("res://data/ui/hud_names_theme.tres")
## The weapon's name shows on need: at a switch or a spawn, then it fades (lane calmhud: fewer elements in a fight)
const WEAPON_NAME_SECONDS: float = 2.5
const LOW_HP_SHARE: float = 0.35 # the screen edge starts to redden below this share of health
const TEAM_NAMES := {CapturePoint.OwnerTeam.BLUE: "Marines", CapturePoint.OwnerTeam.RED: "Smugglers"}

@onready var blue_ticket_label: Label = $TopBanner/HBoxContainer/BlueContainer/BlueTickets
@onready var red_ticket_label: Label = $TopBanner/HBoxContainer/RedContainer/RedTickets
@onready var blue_progress_bar: ProgressBar = $TopBanner/HBoxContainer/BlueContainer/ProgressBar
@onready var red_progress_bar: ProgressBar = $TopBanner/HBoxContainer/RedContainer/ProgressBar
@onready var blue_bleed_label: Label = $TopBanner/BlueBleed
@onready var red_bleed_label: Label = $TopBanner/RedBleed

@onready var flag_a_badge: FlagBadge = $TopBanner/FlagsContainer/FlagA
@onready var flag_b_badge: FlagBadge = $TopBanner/FlagsContainer/FlagB
@onready var flag_c_badge: FlagBadge = $TopBanner/FlagsContainer/FlagC

@onready var hp_bar: ProgressBar = $BottomLeft/HPBar
@onready var hp_label: Label = $BottomLeft/HPLabel
@onready var ammo_label: Label = $BottomRight/AmmoLabel
@onready var weapon_label: Label = $BottomRight/WeaponLabel
@onready var reload_label: Label = $ReloadLabel

@onready var bandage_cd_bar: ProgressBar = $BottomCenter/Bandage/CDBar
@onready var blazing_cd_bar: ProgressBar = $BottomCenter/Blazing/CDBar
@onready var blazing_label: Label = $BottomCenter/Blazing/Label
@onready var bandage_label: Label = $BottomCenter/Bandage/Label

@onready var crosshair: Crosshair = $Crosshair
@onready var hit_marker: HitMarker = $HitMarker
@onready var kill_feed: KillFeed = $KillFeed
@onready var scoreboard: Scoreboard = $Scoreboard
@onready var announcer: Label = $Announcer
@onready var zone_status: Control = $ZoneStatus
@onready var zone_label: Label = $ZoneStatus/Label
@onready var zone_bar: ProgressBar = $ZoneStatus/Bar
@onready var respawn_label: Label = $RespawnLabel
@onready var vignette: ColorRect = $Vignette

# Two players, so a headshot's ping is not cut off by the next body-shot tick
var tick_player := AudioStreamPlayer.new()
var ping_player := AudioStreamPlayer.new()
var event_player := AudioStreamPlayer.new()
## The damage-direction arc and the kill marker (GAME_DESIGN 7.3), made in code
var damage_arc := DamageArc.new()
var kill_marker := KillMarker.new()
var death := DeathLayout.new(self) # lane playui: the death screen's one layout
var juice := JuiceLayer.new() # lane juice: hit numbers, blast flash, streak banner, death card

var _player: Player = null
var _match: GameManager = null
var _flags: Array[CapturePoint] = []
var _announce_tween: Tween = null

func _ready() -> void:
	# The HUD is display-only: never swallow mouse clicks meant for the game
	for node in find_children("*", "Control", true, false):
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for node in get_children():
		_themed(node)
	child_entered_tree.connect(_themed)
	tick_player.stream = SFX_HIT_TICK
	tick_player.volume_db = -8.0
	ping_player.stream = SFX_HIT_PING
	ping_player.volume_db = -4.0
	event_player.volume_db = -5.0
	for player: AudioStreamPlayer in [tick_player, ping_player, event_player]:
		player.bus = &"UI"
		add_child(player)
	add_child(damage_arc)
	add_child(kill_marker)
	add_child(juice)
	add_child(death)
	juice.death = death
	bandage_cd_bar.max_value = BaseCharacter.BANDAGE_COOLDOWN
	blazing_cd_bar.max_value = BaseCharacter.BLAZING_COOLDOWN
	update_abilities(0.0, 0.0)
	scoreboard.close()
	announcer.modulate.a = 0.0
	zone_status.visible = false
	respawn_label.visible = false
	reload_label.visible = false
	blue_bleed_label.visible = false
	red_bleed_label.visible = false
	_set_vignette(0.0)

# ---- wiring -----------------------------------------------------------------------------

## The match this HUD shows: tickets, bleed, kills, flags
func bind_match(game_manager: GameManager) -> void:
	_match = game_manager
	scoreboard.bind_match(game_manager)
	# the bars are full at the match's starting tickets, whatever that number is tuned to
	blue_progress_bar.max_value = MapRegistry.active().tickets
	red_progress_bar.max_value = MapRegistry.active().tickets
	game_manager.tickets_updated.connect(update_tickets)
	game_manager.bleed_rates_updated.connect(update_bleed)
	game_manager.unit_killed.connect(_on_unit_killed)
	juice.bind_match(game_manager)
	game_manager.unit_respawned.connect(_on_unit_respawned)
	game_manager.player_spawned.connect(bind_player)
	for node in get_tree().get_nodes_in_group("capture_points"):
		var flag := node as CapturePoint
		if flag:
			_flags.append(flag)
			flag.state_changed.connect(_on_flag_state_changed.bind(flag))
			flag.ownership_changed.connect(_on_flag_ownership_changed.bind(flag))
	announce(intro_text(), Color(1.0, 0.97, 0.9), 5.0)

## The unit whose health, weapon and abilities are on screen
func bind_player(player: Player) -> void:
	_player = player
	$TopBanner/RosterHeads.set_player(player) # roster heads: the own head gets a rim (lane calmhud)
	damage_arc.bind_player(player)
	juice.bind_player(player)
	player.enemy_hit.connect(show_hit_marker)
	player.health_component.health_changed.connect(update_hp)
	player.weapon_switched.connect(func(_weapon_name: String) -> void: _show_current_weapon())
	for weapon in player.weapons:
		weapon.ammo_changed.connect(_on_ammo_changed.bind(weapon))
		weapon.reload_started.connect(_show_current_weapon)
		weapon.reload_finished.connect(_show_current_weapon)
	update_hp(player.health_component.current_hp, player.health_component.max_hp)
	weapon_label.set_meta(&"calmhud_last", "") # a new life shows the weapon's name again
	_show_current_weapon()

func _on_ammo_changed(_current: int, _max_mag: int, weapon: WeaponBase) -> void:
	if _player and weapon == _player.current_weapon:
		_show_current_weapon()

func _show_current_weapon() -> void:
	var weapon := _player.current_weapon if _player else null
	if weapon:
		update_ammo(weapon.current_ammo, weapon.stats.magazine_size, weapon.weapon_name)
		reload_label.visible = weapon.is_reloading

# ---- what the match tells us ------------------------------------------------------------

# Body hit: small white X and a light tick. Headshot: larger red X and an exaggerated ping.
func show_hit_marker(is_headshot: bool) -> void:
	hit_marker.flash(is_headshot)
	(ping_player if is_headshot else tick_player).play()

func update_tickets(blue: int, red: int) -> void:
	blue_ticket_label.text = str(blue)
	red_ticket_label.text = str(red)
	blue_progress_bar.value = blue
	red_progress_bar.value = red

## A side that is losing tickets to the flags is told so, next to its count
func update_bleed(blue_interval: float, red_interval: float) -> void:
	blue_bleed_label.visible = blue_interval > 0.0
	red_bleed_label.visible = red_interval > 0.0
	blue_bleed_label.text = "bleeding fast" if blue_interval > 0.0 and blue_interval < GameManager.BLEED_TWO_FLAGS_INTERVAL else "bleeding"
	red_bleed_label.text = "bleeding fast" if red_interval > 0.0 and red_interval < GameManager.BLEED_TWO_FLAGS_INTERVAL else "bleeding"

func update_hp(current: float, max_hp: float) -> void:
	hp_bar.max_value = max_hp
	hp_bar.value = current
	hp_label.text = "%d / %d" % [int(current), int(max_hp)] # drawn on the green bar: the bar says what it is
	var share := current / maxf(1.0, max_hp)
	_set_vignette(clampf(1.0 - share / LOW_HP_SHARE, 0.0, 1.0) if current > 0.0 else 0.0)

func update_ammo(current: int, max_mag: int, weapon_name: String) -> void:
	ammo_label.text = "%d / %d" % [current, max_mag]
	weapon_label.text = weapon_name
	OnNeed.on_change(weapon_label, weapon_name, WEAPON_NAME_SECONDS)

## Gives a Control the HUD's theme (a CanvasLayer passes no theme down, so each top Control gets it)
func _themed(node: Node) -> void:
	if node is Control and (node as Control).theme == null:
		(node as Control).theme = NAMES_THEME if (node is Scoreboard or node is KillFeed) else HUD_THEME

func update_abilities(bandage_cd: float, blazing_cd: float) -> void:
	bandage_cd_bar.value = clampf(BaseCharacter.BANDAGE_COOLDOWN - bandage_cd, 0.0, BaseCharacter.BANDAGE_COOLDOWN)
	blazing_cd_bar.value = clampf(BaseCharacter.BLAZING_COOLDOWN - blazing_cd, 0.0, BaseCharacter.BLAZING_COOLDOWN)

func badge_for(flag_id: String) -> FlagBadge:
	match flag_id:
		"alpha":
			return flag_a_badge
		"bravo":
			return flag_b_badge
		"charlie":
			return flag_c_badge
	return null

func update_flag_badge(flag_id: String, owner_team: int, is_contested: bool, capture_progress: float = 0.0) -> void:
	var badge := badge_for(flag_id)
	if badge:
		badge.show_state(owner_team, is_contested, capture_progress)

func _on_flag_state_changed(flag: CapturePoint) -> void:
	update_flag_badge(flag.point_id, int(flag.current_owner), flag.is_contested, flag.capture_progress)

# Rising chime when the Bluejackets gain a flag or strip one from the enemy, falling chime when they lose one
func _on_flag_ownership_changed(new_owner: CapturePoint.OwnerTeam, old_owner: CapturePoint.OwnerTeam, flag: CapturePoint) -> void:
	var good_for_blue := new_owner == CapturePoint.OwnerTeam.BLUE or old_owner == CapturePoint.OwnerTeam.RED
	_play_event(SFX_CAPTURE if good_for_blue else SFX_FLAG_LOST)
	if new_owner == CapturePoint.OwnerTeam.NEUTRAL:
		announce("%s lost %s: %s" % [TEAM_NAMES[old_owner], flag.short_name, flag.point_name], FlagBadge.NEUTRAL_COLOR)
	else:
		announce("%s took %s: %s" % [TEAM_NAMES[new_owner], flag.short_name, flag.point_name],
			FlagBadge.BLUE_COLOR.lightened(0.3) if new_owner == CapturePoint.OwnerTeam.BLUE else FlagBadge.RED_COLOR.lightened(0.3))

func _on_unit_killed(victim: BaseCharacter, killer: BaseCharacter, is_headshot: bool) -> void:
	kill_feed.add_kill(victim, killer, is_headshot)
	if killer != null and killer == _player:
		kill_marker.flash(is_headshot) # its own sound, ring and word (lane killmark)

func _on_unit_respawned(unit: BaseCharacter) -> void:
	if unit == _player:
		_play_event(SFX_RESPAWN)

func _play_event(stream: AudioStream) -> void:
	event_player.stream = stream
	event_player.play()

## A line under the top banner that fades after a few seconds (flag news, the match intro)
func announce(text: String, colour: Color = Color.WHITE, seconds: float = ANNOUNCE_SECONDS) -> void:
	if NetServer.lean: # the HUD is disabled there: its tweens never end (feature leaks)
		return
	announcer.text = text
	announcer.modulate = colour
	if _announce_tween:
		_announce_tween.kill()
	_announce_tween = create_tween()
	_announce_tween.tween_property(announcer, "modulate:a", 0.0, 0.6).set_delay(seconds)

# ---- what moves every frame -------------------------------------------------------------

func _process(_delta: float) -> void:
	var wants_board := AccessInput.held(&"scoreboard")
	if wants_board != scoreboard.visible:
		if wants_board:
			scoreboard.open()
		else:
			scoreboard.close()
	if not is_instance_valid(_player):
		return
	update_abilities(_player.bandage_cooldown_timer, _player.blazing_cooldown_timer)
	# the hint names the control in use: the key, or the touch button's own label
	var on_touch: bool = _player.touch != null and _player.touch.active
	bandage_label.text = "[%s] Bandage" % (TouchControls.LABELS[&"bandage"] if on_touch else AccessInput.label_of(AccessInput.binding_of(&"ability_bandage")))
	blazing_label.text = "[%s] Blazing" % (TouchControls.LABELS[&"blazing"] if on_touch else AccessInput.label_of(AccessInput.binding_of(&"ability_blazing")))
	blazing_label.modulate = Color(1.0, 0.6, 0.2) if _player.is_blazing_active() else Color.WHITE
	var dead := _player.health_component.is_dead
	crosshair.visible = not dead
	if _player.current_weapon:
		crosshair.show_spread(_player.current_weapon.get_current_spread_angle() * _player.current_spread_scale(), _player.camera.fov)
	ArmsRangeCue.follow(crosshair, _player) # D20 out-of-range cue (feature arms)
	BlockedMark.follow(crosshair, _player) # cover takes the round: a cross on the dot, a dot where it lands (lane coverline)
	RifleRing.follow(crosshair, _player) # lane deadeye: the Long Rifle's charge ring (scripts/roles/rifle_ring.gd)
	MarkCue.follow(self, _player) # lane deadeye: a marked foe's outline through cover and its edge arrow (scripts/roles/mark_cue.gd)
	crosshair.frame_enemy(null if dead else _player) # the ticks frame a far enemy, never draw on it (lane calmhud)
	respawn_label.visible = dead and _match != null
	if respawn_label.visible:
		var left := _match.respawn_time_left(_player)
		respawn_label.text = "Down. Back at the next break or revive" if not is_finite(left) else "Down. Back in the fight in %d" % maxi(0, ceili(left))
		respawn_label.text = FieldKitchen.respawn_text(respawn_label.text, _player, left) # lane tools t3: the field kitchen is named
	_show_zone()

# Inside a capture zone the player sees whose it is becoming and how far along it is
func _show_zone() -> void:
	var here: CapturePoint = null
	for flag in _flags:
		if flag.blue_occupants.has(_player):
			here = flag
			break
	zone_status.visible = here != null
	if here == null:
		return
	zone_bar.value = absf(here.capture_progress)
	var mine := here.current_owner == CapturePoint.OwnerTeam.BLUE and here.capture_progress >= 100.0
	if here.is_contested:
		zone_label.text = "%s: contested" % here.point_name
	elif mine:
		zone_label.text = "%s: secured" % here.point_name
	else:
		zone_label.text = "%s: capturing" % here.point_name

func _set_vignette(strength: float) -> void:
	(vignette.material as ShaderMaterial).set_shader_parameter("strength", strength)

# A node made in a member's initializer joins the tree in _ready; when this node is freed without ever entering the tree
# (a Main the web build's guard drops, scripts/front/match_loader.gd), it goes with this one instead of leaking
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for held: Variant in [tick_player, ping_player, event_player, damage_arc, kill_marker, juice, death]:
			if is_instance_valid(held) and (held as Node).get_parent() == null:
				(held as Node).free()

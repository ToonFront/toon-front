extends RefCounted
# A death on a busy screen (lane playui): tests/suites/playui_death.gd measures it, tools/death_sheet.gd shoots it.
# `t` is the running TestCase.

## room: "" conquest, "beginner" the beginner room's respawn screen, "escort", "siege"
static func start(t: Object, room: String, rng: int) -> Dictionary:
	MatchModes.reset()
	MapRegistry.reset()
	if room in ["escort", "siege"]:
		NetBoot.options["mode"] = room
	await t.boot(rng)
	await t.freeze_ai()
	await t.sim_seconds(2.0)
	var p: Player = t.player()
	if room == "beginner":
		for layer in t.main_node.find_children("*", "StoryLayer", true, false):
			layer.set("beginner", true)
	var foes: Array = t.team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)
	var foe: BaseCharacter = foes[0] if not foes.is_empty() else null
	if foe:
		t.place(foe, p.global_position - p.global_transform.basis.z * 12.0, rad_to_deg(p.rotation.y) + 180.0)
	await t.sim_seconds(3.0)
	return {"p": p, "foe": foe}

static func stop(t: Object) -> void:
	await t.unboot()
	NetBoot.options.erase("mode")
	MatchModes.reset()
	MapRegistry.reset()

static func killcam(t: Object) -> Killcam:
	var found: Array = t.main_node.find_children("*", "Killcam", false, false)
	return found[0] if not found.is_empty() else null

## A flag line, the final stand line, a full kill feed, a refused tool press, a commander's card, a reload
static func busy(t: Object, p: Player, foe: BaseCharacter) -> void:
	var hud: HUD = t.main_node.get_node("HUD")
	hud.announce("Smugglers took B: The Lighthouse Steps", Color.WHITE)
	if foe:
		for m in t.team_units(foe.team).slice(0, 5):
			hud.kill_feed.add_kill(p, m, true)
	var layer := t.main_node.get_node_or_null("RoleLayer") as RoleLayer
	if layer:
		layer.explain("Nothing to hook there")
	for banner in hud.find_children("*", "ArcBanner", true, false):
		banner.set("_flash_text", "REPRIEVE: Smugglers +10 tickets")
		banner.set("_flash_left", 3.0)
		banner.call("refresh")
	for voice in t.main_node.find_children("*", "CommanderVoice", true, false): # the own commander speaks: a radio card
		(voice as CommanderVoice).speak(p.team, "match_start", {}, true)
	for words in t.main_node.find_children("*", "ToolWords", true, false): # a kill by a tool's hand: its cartoon word
		if foe:
			(words as ToolWords).show_word(&"sandbag_whump", foe.global_position)
	var weapon := p.current_weapon
	if weapon and not p.health_component.is_dead:
		weapon.current_ammo = 3
		weapon.call("start_reload") # dead in the middle of a reload

## The dead player's keg, trap or last shot still takes foe number `i` down: the KO mark, the feed, the streak banner
static func ko(t: Object, p: Player, i: int) -> bool:
	var foes: Array = t.team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)
	var up := foes.filter(func(u: BaseCharacter) -> bool: return not u.health_component.is_dead)
	if up.size() <= i: # a siege before its horde: the mark alone
		(t.main_node.get_node("HUD") as HUD).kill_marker.flash()
		return false
	var v: BaseCharacter = up[i]
	v.health_component.take_damage(1000.0, false, p, t.body_point(v))
	return true

## The killer is a human player: Report and Mute under the killcam's bar
static func safety(t: Object, foe: BaseCharacter) -> void:
	for menu in t.main_node.find_children("*", "SafetyMenu", true, false):
		menu.set("_killer", foe)
		menu.call("_on_killcam_started")

extends "res://tests/lib/test_case.gd"
# Frames for the finale's LOOK sheet (lane finale, 2026-11-28): the end of a match from the quiet beat to the full
# results, a loser's pratfall up close, and the share card with its award line (wide and phone). A headless engine
# draws nothing: run it in a headless mutter (as tools/killmark_sheet.gd), once for each desktop screen:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display finale-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 900 godot --display-driver x11 --fullscreen --fixed-fps 60 --path . \
#       --script tools/finale_sheet.gd -- out=/abs/dir tag=d1920'
#   (the small desktop: --virtual-monitor 1366x768, tag=d1366)
#
# Output: <out>/<tag>_<state>.png for the states below, <out>/<tag>_card_wide.png and <out>/<tag>_card_phone.png.
# tools/finale_sheet.py builds the sheet from them.

## state -> seconds after the match's end (the reveal is at Finale.QUIET_S = 2.5 s)
const STATES := {"beat": 1.2, "reveal": 2.6, "poses": 3.0, "rows": 4.6, "full": 6.2}
const ORDER := ["beat", "reveal", "poses", "rows", "full"]

func run() -> void:
	timeout_sec = 900.0
	var out := str(arg("out", ProjectSettings.globalize_path("user://finale_sheet")))
	var tag := str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	await boot(int(arg("seed", 11)))
	await sim_seconds(float(arg("live", 60.0)))
	var window := root.get_texture().get_size()
	print("WINDOW %dx%d" % [window.x, window.y])
	gm.end_match(gm.blue_tickets >= gm.red_tickets)
	var ended := Time.get_ticks_msec()
	var t := 0.0
	var loser: BaseCharacter = null
	for state: String in ORDER:
		while t < float(STATES[state]):
			await process_frame
			t += 1.0 / 60.0
		await _shot(out.path_join("%s_%s.png" % [tag, state]))
		var f := main_node.get_node_or_null("Finale")
		print("TILE %s_%s t=%.2f reveal_at=%.2f" % [tag, state, t, float(f.get("reveal_at")) if f else -1.0])
		if state == "poses":
			loser = _a_loser()
	if loser:
		await _close_up(loser, out.path_join("%s_pratfall.png" % tag))
	print("ENDED %.1f s wall" % ((Time.get_ticks_msec() - ended) / 1000.0))
	await _cards(out, tag)
	check("finale sheet frames taken", true)
	await unboot()

func _a_loser() -> BaseCharacter:
	var won := BaseCharacter.Team.BLUE if gm.winner_is_blue else BaseCharacter.Team.RED
	for u: BaseCharacter in team_units(BaseCharacter.Team.RED if won == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE):
		if not u.health_component.is_dead and u.visual and not u is Player:
			return u
	return null

## A camera 3.2 m in front of the loser, at chest height, looking at its hips
func _close_up(u: BaseCharacter, path: String) -> void:
	var cam := Camera3D.new()
	cam.fov = 50.0
	root.add_child(cam)
	var fwd := u.global_transform.basis.z
	fwd.y = 0.0
	cam.global_position = u.global_position + fwd.normalized() * 3.2 + Vector3(0.6, 1.3, 0.0)
	cam.look_at(u.global_position + Vector3(0, 0.5, 0))
	var screen := main_node.get_node_or_null("GameOverScreen") as CanvasItem
	var was := screen.visible if screen else false
	if screen:
		screen.visible = false
	cam.make_current()
	await frames(2)
	await _shot(path)
	if screen:
		screen.visible = was
	cam.queue_free()

## The Play of the Match's share card in both layouts, through a SubViewport of the card's own size
func _cards(out: String, tag: String) -> void:
	var results := main_node.get_node_or_null("ArcResults")
	# the finale picks the Play of the Match at reveal + Finale.REPLAY_AT_S (about 7 s after the end), later than the
	# last tile: wait for it up to 5 s (2026-11-28: the first lane sheet took the cards at 6.2 s and found none)
	var waited := 0
	while results and (results.get("potm") as Dictionary).is_empty() and waited < 300:
		await process_frame
		waited += 1
	print("CARD waited %d frames for the Play of the Match" % waited)
	var potm: Dictionary = results.get("potm") if results else {}
	if potm.is_empty():
		print("CARD none: no Play of the Match")
		return
	var spec: Dictionary = ShareCard.spec(potm)
	print("CARD award \"%s\"" % str(spec.get("award", "")))
	for layout in ["wide", "phone"]:
		var vp := SubViewport.new()
		vp.size = ShareCard.SIZES[layout]
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		vp.process_mode = Node.PROCESS_MODE_ALWAYS
		root.add_child(vp)
		var card := ShareCard.make(spec, layout, null)
		vp.add_child(card)
		await frames(3)
		await RenderingServer.frame_post_draw
		vp.get_texture().get_image().save_png(out.path_join("%s_card_%s.png" % [tag, layout]))
		vp.queue_free()

func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)

extends "res://tools/snapshot_kits.gd"
# Lane deadeye, D-13: the LOOK frames of the Corsair (id `lookout`) in pixels, shot from the real shoulder camera on the
# Cove's south strip (the helpers and the headless mutter line are those of tools/snapshot_kits.gd; run it at 1366x768):
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1500x850 --wayland-display dd-look -- \
#     sh -c 'env -u WAYLAND_DISPLAY timeout 600 godot --display-driver x11 --resolution 1366x768 --path . \
#       --script tools/deadeye/look_frames.gd -- out=/abs/dir tag=look'
#
# Frames <out>/<tag>_<shot>.png:
#   ring_half, ring_full   the scope crosshair with the charge ring (the real charge: ADS held, 0.7 s and 1.4 s)
#   glint_30, glint_60     the glint from a Boarder's camera at 30 m and 60 m (the Corsair aims, charge 70 %)
#   mark_cover             a foe behind a box, marked: the outline through the wall
#   mark_edge              a marked foe behind the player: the arrow at the screen edge
#   cloak_4, cloak_10      a cloaked Corsair at 4 m and 10 m from the foe's camera
#   stab                   the Corsair's own view of a knife stab
#   blackout_in, blackout_out   the Blackout's smoke from inside and from 22 m outside
# Prints the draw calls and the frame time with the smoke up (METRIC lines) and the pixels of each effect.

func run() -> void:
	timeout_sec = 560.0
	_out = arg("out", "user://deadeye_look")
	DirAccess.make_dir_recursive_absolute(_out)
	_tag = arg("tag", "look")
	await boot(5)
	await freeze_ai()
	DisplayServer.window_set_size(Vector2i(1366, 768))
	root.content_scale_size = Vector2i(1366, 768) # the base size too: the frame is a real 1366x768 view
	await frames(4)
	root.size = Vector2i(1366, 768)
	await frames(4)
	print("WINDOW %s viewport %s root.size %s texture %s" % [str(DisplayServer.window_get_size()), str(root.get_visible_rect().size), str(root.size), str(root.get_viewport().get_texture().get_size())])
	var p := player()
	p.set_physics_process(true)
	p.force_mouse_focus = true
	for node in get_nodes_in_group(&"role_stew_pots"):
		node.queue_free()
	var foes: Array = []
	var mates: Array = []
	for u: BaseCharacter in characters():
		if u == p:
			continue
		(foes if u.team != p.team else mates).append(u)
	for u: BaseCharacter in characters():
		if u != p:
			u.set_physics_process(false)
	await shoot_ring(p, foes[0])
	await shoot_glint(p, foes[0], foes[1])
	await shoot_marks_deadeye(p, foes[0], foes[1])
	await shoot_cloak(p, foes[0])
	await shoot_stab(p, foes[0])
	await shoot_blackout(p, foes[0])
	await unboot()

## stand(), then wait out the commander's bark card: a timed effect started before the wait would run out under it
func stand_calm(p: Player, role: StringName, at: Vector3, aim: Vector3) -> Node:
	var state: Node = await stand(p, role, at, aim)
	await sim_seconds(1.5) # the card comes up a moment after the role is set
	await wait_bark()
	return state

## A frame at once (the charge ring fills while a bark wait would run on); prints whether a card is on screen
func shot_now(file: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png(_out.path_join("%s_%s.png" % [_tag, file]))
	print("TILE file=%s_%s.png (bark card up: %s)" % [_tag, file, bark_up()])

## A frame once no card is up, renewing a timed effect (`refresh`) on every wait step so it has not run out under the wait
func shot_with(file: String, refresh: Callable) -> void:
	var waited := 0.0
	refresh.call()
	while bark_up() and waited < 20.0:
		await sim_seconds(0.25)
		waited += 0.25
		refresh.call()
	await sim_seconds(0.1)
	refresh.call()
	await frames(2)
	await shot_now(file)

func _park(units: Array) -> void:
	for u: BaseCharacter in units:
		place(u, Vector3(0.0, -200.0, 0.0))

func _put(u: BaseCharacter, at: Vector3, face: Vector3) -> void:
	place(u, at, rad_to_deg(yaw_towards(at, face)))
	u.set_physics_process(false)

func shoot_ring(p: Player, foe: BaseCharacter) -> void:
	var at := _ground(STRIP + Vector3(40.0, 0.0, 0.0))
	_put(foe, at, STRIP)
	await stand_calm(p, &"lookout", STRIP, at + Vector3(0.0, 1.2, 0.0))
	await frames(30)
	Input.action_press(&"aim")
	await sim_seconds(0.7)
	print("RING charge at the first frame %.2f (aiming %s, focus %s, rifle %s, cooldown %.2f, reloading %s, window %s)" % [RifleCharge.of(p), p.is_aiming, p.has_mouse_focus(), RifleCharge.is_rifle(p.current_weapon), p.current_weapon.fire_cooldown if p.current_weapon else -1.0, p.current_weapon.is_reloading if p.current_weapon else "-", str(root.get_visible_rect().size)])
	await shot_now("ring_half")
	await sim_seconds(0.7)
	print("RING charge at the second frame %.2f" % RifleCharge.of(p))
	await shot_now("ring_full")
	Input.action_release(&"aim")
	await frames(4)
	_park([foe])

## The glint from the foe's camera: a Boarder player, the Corsair (a bot body) aims at him at 30 m and 60 m
func shoot_glint(p: Player, corsair: BaseCharacter, spare: BaseCharacter) -> void:
	_park([spare])
	for metres in [30.0, 60.0]:
		var at := _ground(STRIP + Vector3(metres, 0.0, 0.0))
		Roles.assign(corsair, &"lookout")
		_put(corsair, at, STRIP)
		await stand_calm(p, &"boarder", STRIP, at + Vector3(0.0, 1.0, 0.0))
		await shot_with("glint_%d" % int(metres), func() -> void:
			corsair.set_meta(RifleCharge.META, 0.7)
			KitFx.mark(corsair, RifleCharge.FX, 1.0))
		corsair.set_meta(RifleCharge.META, 0.0)
		var fx := corsair.get_node_or_null(^"KitFx")
		if fx:
			corsair.remove_child(fx)
			fx.queue_free()
		_park([corsair])
		await frames(2)

func shoot_marks_deadeye(p: Player, foe: BaseCharacter, other: BaseCharacter) -> void:
	var board := SpotBoard.of(p.get_tree())
	var at := _ground(STRIP + Vector3(24.0, 0.0, 0.0))
	await stand_calm(p, &"lookout", STRIP, at + Vector3(0.0, 1.2, 0.0))
	var wall := stage_box(_ground(STRIP + Vector3(12.0, 0.0, 0.0)) + Vector3(0.0, 1.6, 0.0), Vector3(1.0, 3.2, 6.0))
	_put(foe, at, STRIP)
	await shot_with("mark_cover", func() -> void: board.mark(foe, p.team, 3.0, p))
	var behind := _ground(STRIP + Vector3(-18.0, 0.0, 4.0))
	_put(other, behind, STRIP)
	_park([foe])
	await shot_with("mark_edge", func() -> void: board.mark(other, p.team, 3.0, p))
	wall.queue_free()
	_park([foe, other])
	await frames(2)

func shoot_cloak(p: Player, corsair: BaseCharacter) -> void:
	for metres in [4.0, 10.0]:
		var at := _ground(STRIP + Vector3(metres, 0.0, 0.0))
		var state: Node = Roles.assign(corsair, &"lookout")
		_put(corsair, at, STRIP)
		await stand_calm(p, &"boarder", STRIP, at + Vector3(0.0, 1.0, 0.0))
		await shot_with("cloak_%d" % int(metres), func() -> void: SlipAway.start(state))
		SlipAway.end(corsair)
		await frames(2)
	_park([corsair])

func shoot_stab(p: Player, foe: BaseCharacter) -> void:
	var at := _ground(STRIP + Vector3(1.8, 0.0, 0.0))
	await stand_calm(p, &"lookout", STRIP, at + Vector3(0.0, 1.0, 0.0))
	_put(foe, at, STRIP) # faces the stabber: 60 from the front
	await frames(2)
	var r := Knife.press(p, Vector3(1.0, 0.0, 0.0))
	print("STAB press: %s" % str(r))
	await frames(6)
	await shot("stab")
	_park([foe])

func shoot_blackout(p: Player, foe: BaseCharacter) -> void:
	var centre := _ground(STRIP + Vector3(22.0, 0.0, 0.0))
	await stand_calm(p, &"lookout", STRIP, centre + Vector3(0.0, 1.0, 0.0))
	var f := Flare.blackout(p, centre)
	await sim_seconds(2.2) # the smoke stands 2.0 s after the call
	var calls_out := _draw_calls()
	var ft_out := await _frame_ms(60)
	await shot("blackout_out")
	place(p, centre)
	await frames(6)
	var calls_in := _draw_calls()
	var ft_in := await _frame_ms(60)
	await shot("blackout_in")
	print("BLACKOUT smoke up: draw calls %d outside, %d inside; frame %.2f ms outside, %.2f ms inside (renderer %s)" % [calls_out, calls_in, ft_out, ft_in, DisplayServer.get_name()])
	metric("deadeye_blackout_draw_calls", float(calls_in))
	metric("deadeye_blackout_frame_ms", ft_in)
	if is_instance_valid(f):
		f.queue_free()
	_park([foe])

func _draw_calls() -> int:
	return int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))

func _frame_ms(n: int) -> float:
	var t0 := Time.get_ticks_usec()
	for i in n:
		await RenderingServer.frame_post_draw
	return float(Time.get_ticks_usec() - t0) / 1000.0 / float(n)

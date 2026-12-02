extends "res://tests/lib/test_case.gd"
# Accessibility (GAME_DESIGN 13.3; research/2026-11-22/trust_access_perf.md 4.3). Each section drives the game the
# way a player does: through the settings file (its keys and defaults are listed in scripts/access/access_settings.gd),
# the pause menu's Accessibility panel, real input events, and the real match. The new classes are named only through
# load(), so the suite also runs, and fails line by line, on a build that does not have them.
#   1 the enemy shape cue        2 colour presets          3 hold or toggle        4 key bindings, the second pause
#   key, the browser's Esc       5 reduced motion, less shake                      6 show sounds, inside hearing range
#   7 volume per bus             8 what is saved           9 the flash gate (tests/lib/flash_probe.gd)

const FlashProbe := preload("res://tests/lib/flash_probe.gd")
const LIFT := Vector3(0.0, 40.0, 0.0) # the staged fights stand high over the Cove: open sky, nothing in between
## Machado, Oliveira and Fernandes (2009), full severity, on linear RGB
const SIMULATIONS := {
	"protanopia": [Vector3(0.152286, 1.052583, -0.204868), Vector3(0.114503, 0.786281, 0.099216), Vector3(-0.003882, -0.048116, 1.051998)],
	"deuteranopia": [Vector3(0.367322, 0.860646, -0.227968), Vector3(0.280085, 0.672501, 0.047413), Vector3(-0.011820, 0.042940, 0.968881)],
	"tritanopia": [Vector3(1.255528, -0.076749, -0.178779), Vector3(-0.078411, 0.930809, 0.147602), Vector3(0.004733, 0.691367, 0.303900)],
}
const TEAM_APART_DE: float = 40.0 # CIE76: the two teams, seen through the preset's deficiency
const GROUND_APART_DE: float = 25.0 # CIE76: each team against every ground colour of every map
const GREY_APART_L: float = 30.0 # high contrast: the teams' lightness apart, so it reads in greys

var settings_path := ""
var S = null # AccessSettings (scripts/access/access_settings.gd), or null on a build without it
var I = null # AccessInput
var C = null # SoundCues

func run() -> void:
	timeout_sec = 290.0
	settings_path = "user://access_check_%d.cfg" % OS.get_process_id()
	S = _script("access_settings")
	I = _script("access_input")
	C = _script("sound_cues")
	await section_enemy_cue()
	await section_colour_presets()
	await section_hold_or_toggle()
	await section_bindings()
	await section_motion()
	await section_sounds()
	await section_volumes()
	await section_saved()
	await section_flash_gate()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(settings_path))

# ---- helpers -----------------------------------------------------------------------------

func _script(file: String) -> Variant:
	var path := "res://scripts/access/%s.gd" % file
	return load(path) if ResourceLoader.exists(path) else null

## Writes the settings file a player would have, and points the game at it
func write_settings(access: Dictionary, keys: Dictionary = {}) -> void:
	var config := ConfigFile.new()
	config.set_value("other_lane", "kept", 42) # another part of the game's section must survive every save
	for key in access:
		config.set_value("access", key, access[key])
	for key in keys:
		config.set_value("keys", key, keys[key])
	config.save(settings_path)
	GameSettings.config_path = settings_path

func boot_with(access: Dictionary, keys: Dictionary = {}, rng_seed: int = 1) -> void:
	write_settings(access, keys)
	await boot(rng_seed)
	await freeze_ai()
	var p := player()
	if p:
		p.force_mouse_focus = true

func foes() -> Array:
	return team_units(BaseCharacter.Team.RED)

func mates() -> Array:
	return team_units(BaseCharacter.Team.BLUE).filter(func(c): return not c is Player)

func access_layer() -> Node:
	return main_node.get_node_or_null("AccessLayer") if main_node else null

## Opens the pause menu and its Accessibility panel, as a click would; null where there is none
func open_panel() -> Node:
	var menu: PauseMenu = main_node.pause_menu
	menu.open()
	var button := menu.get_node_or_null("Root/Panel/Rows/AccessButton") as Button
	if button == null:
		return null
	button.pressed.emit()
	await process_frame
	return access_layer().panel

func close_panel(panel: Node) -> void:
	if panel:
		panel.close()
	main_node.pause_menu.close()
	await frames(2)

func control(panel: Node, node_name: String) -> Control:
	return panel.find_child(node_name, true, false) as Control if panel else null

func key_event(code: Key, pressed: bool) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	return ev

func tap_key(code: Key) -> void:
	Input.parse_input_event(key_event(code, true))
	await frames(1)
	Input.parse_input_event(key_event(code, false))
	await frames(2)

func tap_mouse(button: MouseButton) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = button
		ev.pressed = down
		Input.parse_input_event(ev)
		await frames(1)
	await frames(1)

# The marks drawn over a unit's head: top-level meshes under its visual with a billboard material
func head_marks(unit: BaseCharacter) -> Array:
	var out := []
	for node in unit.get_node("CharacterModel").find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.top_level and mesh_instance.mesh != null and billboard_of(mesh_instance) != null:
			out.append(mesh_instance)
	return out

func billboard_of(mesh_instance: MeshInstance3D) -> BaseMaterial3D:
	var materials: Array = [mesh_instance.material_override]
	if mesh_instance.mesh:
		for i in mesh_instance.mesh.get_surface_count():
			materials.append(mesh_instance.get_surface_override_material(i))
			materials.append(mesh_instance.mesh.surface_get_material(i))
	for material in materials:
		if material is BaseMaterial3D and (material as BaseMaterial3D).billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
			return material
	return null

## Whether a head mark reaches the screen: shown, and either drawn over walls or with nothing between it and the lens
func drawn(mark: MeshInstance3D) -> bool:
	if mark == null or not mark.is_visible_in_tree():
		return false
	if billboard_of(mark).no_depth_test:
		return true
	var camera := root.get_camera_3d()
	return camera.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(camera.global_position, mark.global_position, 1)).is_empty()

func any_drawn(unit: BaseCharacter) -> bool:
	return head_marks(unit).any(func(m): return drawn(m))

## The corners of a mark's outline (its convex hull, seen face on)
func corners(mark: MeshInstance3D) -> int:
	var points := PackedVector2Array()
	for s in mark.mesh.get_surface_count():
		for v: Vector3 in mark.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			points.append(Vector2(snappedf(v.x, 0.001), snappedf(v.y, 0.001)))
	var hull := Geometry2D.convex_hull(points)
	return maxi(0, hull.size() - 1)

## A mark's height on screen as a share of the view's height. A fixed_size material scales the mesh by its view depth.
func screen_share(mark: MeshInstance3D) -> float:
	var camera := root.get_camera_3d()
	var tall := mark.mesh.get_aabb().size.y * mark.global_transform.basis.get_scale().y
	if billboard_of(mark).fixed_size:
		tall *= (mark.global_position - camera.global_position).dot(-camera.global_transform.basis.z)
	var up := camera.global_transform.basis.y * tall * 0.5
	return absf(camera.unproject_position(mark.global_position + up).y - camera.unproject_position(mark.global_position - up).y) / root.get_visible_rect().size.y

func wall(at: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	main_node.add_child(body)
	body.global_position = at
	return body

## Stages the player at LIFT facing -Z, level, and a unit `metres` ahead of it
func stage(p: Player, unit: BaseCharacter, metres: float, side: float = 0.0) -> void:
	place(p, LIFT, 0.0)
	p.camera_pivot.rotation.x = 0.0
	place(unit, LIFT + Vector3(side, 0.0, -metres))
	await frames(3)

# ---- 1 the enemy shape cue ---------------------------------------------------------------

func section_enemy_cue() -> void:
	await boot_with({})
	var p := player()
	var foe: BaseCharacter = foes()[0]
	var mate: BaseCharacter = mates()[0]
	await stage(p, foe, 30.0)
	place(mate, LIFT + Vector3(5.0, 0.0, -12.0))
	await frames(3)
	var foe_marks := head_marks(foe)
	var mate_marks := head_marks(mate)
	var foe_mark: MeshInstance3D = foe_marks[0] if not foe_marks.is_empty() else null
	var mate_mark: MeshInstance3D = mate_marks[0] if not mate_marks.is_empty() else null
	if not check("an enemy and a mate in the open each carry a head mark that reaches the screen", drawn(foe_mark) and drawn(mate_mark),
			"enemy %s, mate %s" % [drawn(foe_mark), drawn(mate_mark)]):
		await unboot()
		return
	var foe_corners := corners(foe_mark)
	var mate_corners := corners(mate_mark)
	check("an enemy reads by shape, not colour alone: its mark has its own outline (Xbox AG 103)", foe_corners != mate_corners and foe_corners >= 3,
		"enemy mark %d corners, mate mark %d" % [foe_corners, mate_corners])
	var share_30 := screen_share(foe_mark)
	metric("enemy_cue_share_30m", share_30)
	between("at 30 m the enemy's mark is 3-6 % of the view's height (2 mm or more on a 6.1-inch phone held sideways)", share_30, 0.03, 0.06)
	place(foe, LIFT + Vector3(0.0, 0.0, -60.0))
	await frames(2)
	between("and at 60 m it keeps that size", screen_share(foe_mark), 0.03, 0.06)
	place(foe, LIFT + Vector3(0.0, 0.0, -30.0))
	await frames(2)
	var tall := foe_mark.mesh.get_aabb().size.y * foe_mark.global_transform.basis.get_scale().y
	var tip := foe_mark.global_position.y - tall * 0.5
	var head_top := foe.global_position.y + (foe.get_node("CharacterModel") as CharacterVisual).model_height
	check("the mark floats clear above the head: it never covers the face", tip >= head_top, "lower tip %.2f m, head top %.2f m" % [tip - LIFT.y, head_top - LIFT.y])

	# behind cover: the body hidden from the lens, the spot above the head in plain sight
	var cover := wall(foe.global_position + Vector3(0.0, (head_top - foe.global_position.y + 0.05) * 0.5 - 0.5, 1.0), Vector3(8.0, head_top - foe.global_position.y + 1.05, 0.4))
	place(mate, foe.global_position + Vector3(2.0, 0.0, -0.5))
	await frames(3)
	var camera := root.get_camera_3d()
	var spot_open := camera.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(camera.global_position, foe.global_position + Vector3(0.0, head_top - foe.global_position.y + 0.6, 0.0), 1)).is_empty()
	check("an enemy whose body is behind cover shows no mark, even where a mark over its head would clear the wall", not any_drawn(foe) and spot_open,
		"mark drawn: %s; the spot 0.6 m over the head is in sight: %s" % [any_drawn(foe), spot_open])
	check("a mate behind the same cover still shows (you always know where your squad is)", any_drawn(mate))
	# an online player can sit in the red team: then the blue units are the enemy and must not show through walls
	p.team = BaseCharacter.Team.RED
	place(mate, foe.global_position + Vector3(-2.0, 0.0, -0.5))
	await frames(3)
	check("a player on the red team (online): the blue unit behind cover shows no mark, the red mate does",
		not any_drawn(mate) and any_drawn(foe), "blue unit drawn %s, red mate drawn %s" % [any_drawn(mate), any_drawn(foe)])
	p.team = BaseCharacter.Team.BLUE
	cover.queue_free()
	await frames(3)
	check("the same enemy out of cover shows its mark again", any_drawn(foe))
	# the switch: outline alone
	var panel := await open_panel()
	var cue_switch := control(panel, "EnemyCue") as CheckButton
	if cue_switch:
		cue_switch.button_pressed = false
	await close_panel(panel)
	place(mate, LIFT + Vector3(5.0, 0.0, -12.0))
	await frames(3)
	check("the panel's \"Diamond over enemies\" switch off: no mark over enemies, the mates' marks stay", cue_switch != null and not any_drawn(foe) and any_drawn(mate))
	if S:
		S.reset()
	await unboot()

# ---- 2 colour presets --------------------------------------------------------------------

static func linear(c: Color) -> Vector3:
	var f := func(x: float) -> float: return x / 12.92 if x <= 0.04045 else pow((x + 0.055) / 1.055, 2.4)
	return Vector3(f.call(c.r), f.call(c.g), f.call(c.b))

## CIE L*a*b* of a colour as seen through a deficiency ("" = normal vision)
static func lab_seen(c: Color, deficiency: String) -> Vector3:
	var l := linear(c)
	if deficiency != "":
		var m: Array = SIMULATIONS[deficiency]
		l = Vector3(clampf(m[0].dot(l), 0.0, 1.0), clampf(m[1].dot(l), 0.0, 1.0), clampf(m[2].dot(l), 0.0, 1.0))
	var xyz := Vector3(0.4124 * l.x + 0.3576 * l.y + 0.1805 * l.z, 0.2126 * l.x + 0.7152 * l.y + 0.0722 * l.z, 0.0193 * l.x + 0.1192 * l.y + 0.9505 * l.z)
	xyz = Vector3(xyz.x / 0.95047, xyz.y, xyz.z / 1.08883)
	var f := func(t: float) -> float: return pow(t, 1.0 / 3.0) if t > 0.008856 else 7.787 * t + 16.0 / 116.0
	var fx: float = f.call(xyz.x)
	var fy: float = f.call(xyz.y)
	var fz: float = f.call(xyz.z)
	return Vector3(116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - fz))

## Every ground colour a unit stands against: the ground shader's defaults and each map's own
func ground_colours() -> Array:
	var out := []
	var source := FileAccess.get_file_as_string("res://shaders/ground.gdshader")
	var pattern := RegEx.create_from_string("uniform vec4 \\w+ : source_color = vec4\\(([0-9.]+), ([0-9.]+), ([0-9.]+)")
	for found in pattern.search_all(source):
		out.append(Color(found.get_string(1).to_float(), found.get_string(2).to_float(), found.get_string(3).to_float()))
	for id in MapRegistry.ids():
		for value in MapRegistry.get_def(id).ground_params.values():
			if value is Color:
				out.append(value)
	return out

func section_colour_presets() -> void:
	var grounds := ground_colours()
	check("the ground colours to stand out from are read (shader defaults and every map)", grounds.size() >= 20, "%d colours" % grounds.size())
	# the reason for the presets: the default Crimson against the ground, seen by a deuteranope
	var worst_default := INF
	for g in grounds:
		worst_default = minf(worst_default, lab_seen(CharacterVisual.TEAM_COLORS[BaseCharacter.Team.RED], "deuteranopia").distance_to(lab_seen(g, "deuteranopia")))
	metric("default_crimson_vs_ground_deuteranopia_de", worst_default)
	for preset in ["deuteranopia", "protanopia", "tritanopia", "high_contrast"]:
		await boot_with({"colour_preset": preset})
		var blue_visual := mates()[0].get_node("CharacterModel") as CharacterVisual
		var red_visual := foes()[0].get_node("CharacterModel") as CharacterVisual
		var blue := blue_visual.team_color()
		var red := red_visual.team_color()
		var outline := (red_visual.model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).material_overlay as ShaderMaterial
		var seen_by: Array = SIMULATIONS.keys() if preset == "high_contrast" else [preset]
		var team_de := INF
		var ground_de := INF
		for deficiency: String in seen_by + [""]:
			team_de = minf(team_de, lab_seen(blue, deficiency).distance_to(lab_seen(red, deficiency)))
			for g in grounds:
				ground_de = minf(ground_de, minf(lab_seen(blue, deficiency).distance_to(lab_seen(g, deficiency)), lab_seen(red, deficiency).distance_to(lab_seen(g, deficiency))))
		check("%s: seen through %s, the teams stand %.0f apart or more (CIE76)" % [preset, "/".join(seen_by), TEAM_APART_DE], team_de >= TEAM_APART_DE, "%.1f" % team_de)
		check("%s: each team stands %.0f or more from every ground colour of every map" % [preset, GROUND_APART_DE], ground_de >= GROUND_APART_DE,
			"worst %.1f (Crimson %s)" % [ground_de, red.to_html(false)])
		check("%s: the outline on the units is the preset's colour" % preset, outline != null and (outline.get_shader_parameter("outline_color") as Color).is_equal_approx(red))
		check("%s: the kill feed and the flag badges use the same team colours" % preset,
			KillFeed.team_color(BaseCharacter.Team.RED).is_equal_approx(red) and KillFeed.team_color(BaseCharacter.Team.BLUE).is_equal_approx(blue))
		if preset == "high_contrast":
			var grey := absf(lab_seen(blue, "").x - lab_seen(red, "").x)
			check("high_contrast: the teams also differ in lightness by %.0f or more (it reads in greys)" % GREY_APART_L, grey >= GREY_APART_L, "%.1f" % grey)
		await unboot()
	# live, from the panel, with a preview
	await boot_with({})
	var red_visual := foes()[0].get_node("CharacterModel") as CharacterVisual
	var before := red_visual.team_color()
	check("by default the teams wear the game's own colours", before == CharacterVisual.TEAM_COLORS[BaseCharacter.Team.RED] and mates()[0].get_node("CharacterModel").team_color() == CharacterVisual.TEAM_COLORS[BaseCharacter.Team.BLUE])
	var panel := await open_panel()
	var picker := control(panel, "ColourPreset") as OptionButton
	var swatch := control(panel, "Smugglers") as ColorRect
	if picker:
		picker.select(4)
		picker.item_selected.emit(4)
	await process_frame
	var preview_ok := swatch != null and not swatch.color.is_equal_approx(before)
	await close_panel(panel)
	check("picking a preset in the panel repaints the units at once, and its preview shows the new colours",
		picker != null and preview_ok and not red_visual.team_color().is_equal_approx(before) and swatch.color.is_equal_approx(red_visual.team_color()))
	if S:
		S.reset()
	await unboot()

# ---- 3 hold or toggle ----------------------------------------------------------------------

func section_hold_or_toggle() -> void:
	await boot_with({})
	var p := player()
	p.set_physics_process(true) # the player reads its input in its physics step
	Input.parse_input_event(_mouse(MOUSE_BUTTON_RIGHT, true))
	await frames(3)
	var held_aim := p.is_aiming
	Input.parse_input_event(_mouse(MOUSE_BUTTON_RIGHT, false))
	await frames(3)
	check("hold (the default): aim is on while the button is down and off when it is let go", held_aim and not p.is_aiming)
	await unboot()

	await boot_with({"aim_mode": "toggle", "scoreboard_mode": "toggle", "orders_mode": "toggle"})
	p = player()
	p.set_physics_process(true)
	await tap_mouse(MOUSE_BUTTON_RIGHT)
	var after_one := p.is_aiming
	await frames(10)
	var still := p.is_aiming
	await tap_mouse(MOUSE_BUTTON_RIGHT)
	check("toggle: one click turns aim on and it stays on; the next click turns it off", after_one and still and not p.is_aiming,
		"after a click %s, 10 frames later %s, after the next %s" % [after_one, still, p.is_aiming])
	await tap_mouse(MOUSE_BUTTON_RIGHT)
	var on_before := p.is_aiming
	p.health_component.take_damage(500.0, false, foes()[0], body_point(p))
	await frames(3)
	gm._respawn(p)
	await frames(3)
	check("a toggled aim does not outlive the life it was switched on in", on_before and not p.is_aiming)
	await tap_key(KEY_TAB)
	var board_on: bool = main_node.hud.scoreboard.visible
	await frames(10)
	var board_still: bool = main_node.hud.scoreboard.visible
	await tap_key(KEY_TAB)
	check("toggle: Tab opens the scoreboard and it stays open; Tab again closes it", board_on and board_still and not main_node.hud.scoreboard.visible)
	var wheel: Node = null
	for node in main_node.find_children("*", "Control", true, false):
		if node.has_signal("picked") and "is_open" in node:
			wheel = node
	if wheel:
		await tap_key(KEY_C)
		var wheel_open: bool = wheel.is_open
		await frames(20)
		var wheel_still: bool = wheel.is_open
		await tap_key(KEY_C)
		check("toggle: C opens the order wheel and it stays open; C again gives the order and closes it", wheel_open and wheel_still and not wheel.is_open)
	else:
		skip("the order wheel in toggle mode", "no order wheel in this match")
	if S:
		S.reset()
	await unboot()

func _mouse(button: MouseButton, pressed: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	return ev

# ---- 4 key bindings ------------------------------------------------------------------------

func section_bindings() -> void:
	# a binding in the file: Reload on T
	await boot_with({}, {"reload": "key:%d" % KEY_T})
	Input.parse_input_event(key_event(KEY_T, true))
	await frames(1)
	var t_reloads := Input.is_action_pressed("reload")
	Input.parse_input_event(key_event(KEY_T, false))
	Input.parse_input_event(key_event(KEY_R, true))
	await frames(1)
	var r_reloads := Input.is_action_pressed("reload")
	Input.parse_input_event(key_event(KEY_R, false))
	await frames(1)
	check("a saved binding is used: Reload on T, and R no longer reloads", t_reloads and not r_reloads)
	# rebind in the panel onto a key Jump has: a swap, said in words
	var panel := await open_panel()
	var reload_button := control(panel, "Key_reload") as Button
	var status := control(panel, "KeyStatus") as Label
	if reload_button:
		reload_button.pressed.emit()
		Input.parse_input_event(key_event(KEY_SPACE, true))
		await process_frame
		Input.parse_input_event(key_event(KEY_SPACE, false))
		await process_frame
	var space := key_event(KEY_SPACE, true)
	var t := key_event(KEY_T, true)
	check("binding Reload to Space, which Jump has, swaps them: Reload on Space, Jump on T, and the panel says so",
		reload_button != null and InputMap.action_has_event("reload", space) and InputMap.action_has_event("jump", t) and not InputMap.action_has_event("jump", space)
		and status.text.contains("Jump"), status.text if status else "no panel")
	var after := FileAccess.get_file_as_string(settings_path)
	check("the new bindings are saved at once, beside the file's other sections",
		after.contains("reload=\"key:%d\"" % KEY_SPACE) and after.contains("jump=\"key:%d\"" % KEY_T) and after.contains("kept=42"))
	await close_panel(panel)
	await unboot()
	GameSettings.config_path = settings_path
	await boot(2)
	check("a new match reads them back", InputMap.action_has_event("jump", t) and InputMap.action_has_event("reload", space))
	# every action, Esc included on a desktop, and a second pause key
	var menu: PauseMenu = main_node.pause_menu
	var p_key := key_event(KEY_P, true)
	check("the pause menu has a second key, P by default", InputMap.has_action("pause_alt") and InputMap.action_has_event("pause_alt", p_key))
	await tap_key(KEY_P)
	var opened := menu.is_open
	await tap_key(KEY_P)
	check("P opens the pause menu and closes it again", opened and not menu.is_open)
	if I:
		I.rebind(&"pause", key_event(KEY_F1, true))
	await tap_key(KEY_F1)
	var f1_opens := menu.is_open
	menu.close()
	await frames(2)
	check("on a desktop Esc's pause moves too (F1 here)", f1_opens)
	if I:
		I.reset_bindings()
	check("Reset keys brings back the game's own: Reload on R, Jump on Space, Pause on Esc",
		InputMap.action_has_event("reload", key_event(KEY_R, true)) and InputMap.action_has_event("jump", space) and InputMap.action_has_event("pause", key_event(KEY_ESCAPE, true)))
	# in a browser Esc is the browser's: pause stays on Esc, and losing the pointer lock pauses
	if I:
		I.force_web = true
	panel = await open_panel()
	var pause_button := control(panel, "Key_pause") as Button
	var alt_button := control(panel, "Key_pause_alt") as Button
	check("in a browser the panel does not offer to move Esc's pause, and offers the second pause key",
		pause_button != null and pause_button.disabled and alt_button != null and not alt_button.disabled)
	if alt_button:
		alt_button.pressed.emit()
		Input.parse_input_event(key_event(KEY_ESCAPE, true))
		await process_frame
		Input.parse_input_event(key_event(KEY_ESCAPE, false))
		await process_frame
	check("in a browser Esc cannot become another action's key (the page never gets it)", InputMap.action_has_event("pause_alt", p_key) and not InputMap.action_has_event("pause_alt", key_event(KEY_ESCAPE, true)))
	await close_panel(panel)
	var layer := access_layer()
	if layer and I:
		var fake := [Input.MOUSE_MODE_CAPTURED]
		var lock_rule: bool = layer.get_script().pause_on_lock_loss
		layer.get_script().pause_on_lock_loss = true
		layer.mouse_mode = func() -> int: return fake[0]
		await frames(2)
		fake[0] = Input.MOUSE_MODE_VISIBLE # the browser's Esc ends the pointer lock
		await frames(2)
		check("in a browser, losing the pointer lock while playing opens the pause menu", menu.is_open)
		menu.close()
		fake[0] = Input.MOUSE_MODE_CAPTURED
		await frames(2)
		layer.get_script().pause_on_lock_loss = lock_rule
		I.force_web = false
	else:
		check("in a browser, losing the pointer lock while playing opens the pause menu", false, "no access layer")
	if S:
		S.reset()
	await unboot()

# ---- 5 reduced motion, less shake --------------------------------------------------------

## Peak camera turn (degrees) and arm roll over 0.4 s after a hit, from a still rig
func shake_after_hit(p: Player) -> Vector2:
	p.camera_pivot.trauma = 0.0
	p.camera_pivot._shake_time = 0.0
	await frames(30)
	p.camera_pivot._shake_time = 0.0
	p.health_component.take_damage(14.0, false, foes()[0], body_point(p))
	var peak := Vector2.ZERO
	for i in 24:
		await frames(1)
		peak.x = maxf(peak.x, rad_to_deg(p.camera.rotation.length()))
		peak.y = maxf(peak.y, absf(rad_to_deg(p.spring_arm.rotation.z)))
	p.health_component.current_hp = 100.0
	return peak

func section_motion() -> void:
	var peaks := {}
	for setting in [{}, {"shake_scale": 0.5}, {"reduced_motion": true}]:
		await boot_with(setting)
		var p := player()
		await stage(p, foes()[0], 12.0)
		peaks[str(setting)] = await shake_after_hit(p)
		await unboot()
	var full: Vector2 = peaks[str({})]
	var half: Vector2 = peaks[str({"shake_scale": 0.5})]
	var still: Vector2 = peaks[str({"reduced_motion": true})]
	metric("shake_peak_deg_full", full.x)
	check("by default a hit shakes the camera and rolls the arm", full.x > 0.2 and full.y > 0.3, "%.2f deg shake, %.2f deg roll" % [full.x, full.y])
	check("reduced motion: no shake and no hit roll", still.x < 0.001 and still.y < 0.001, "%.3f deg shake, %.3f deg roll" % [still.x, still.y])
	between("camera shake at 50 %: the shake is half (ratio to full)", half.x / maxf(full.x, 0.0001), 0.45, 0.55)
	between("camera shake at 50 %: the hit roll is half (ratio to full)", half.y / maxf(full.y, 0.0001), 0.45, 0.55)
	if S:
		S.reset()

# ---- 6 show sounds -------------------------------------------------------------------------

func sound_cues() -> Node:
	return main_node.find_child("SoundCues", true, false)

func shown_cues() -> Array:
	var cues := sound_cues()
	return cues.shown() if cues else []

func clear_cues() -> void:
	var cues := sound_cues()
	if cues:
		cues.cues.clear()

func ear() -> Vector3:
	var cues := sound_cues()
	return cues.listener() if cues else player().global_position

## Puts `unit` at `metres` from the player's ear, at `deg` from straight ahead (+ to the right), level with the ear
## (the staged units float: their physics is frozen)
func put_at(unit: BaseCharacter, metres: float, deg: float) -> void:
	var p := player()
	var forward := -p.global_transform.basis.z
	var right := p.global_transform.basis.x
	var dir := (forward * cos(deg_to_rad(deg)) + right * sin(deg_to_rad(deg))).normalized()
	unit.global_position = ear() + dir * metres
	unit.velocity = Vector3.ZERO

func fire_from(unit: BaseCharacter) -> void:
	unit.current_weapon.current_ammo = unit.current_weapon.stats.magazine_size
	unit.current_weapon.is_reloading = false
	unit.current_weapon.fire_cooldown = 0.0 # the unit's own physics is frozen: nothing counts the cooldown down
	unit.current_weapon.fire(unit.global_position + Vector3(0, 1.4, 0), Vector3.UP, false, unit)
	await frames(2)

func section_sounds() -> void:
	await boot_with({"show_sounds": true})
	var p := player()
	place(p, LIFT, 0.0)
	await frames(3)
	var foe: BaseCharacter = foes()[0]
	var mate: BaseCharacter = mates()[0]
	clear_cues()
	put_at(foe, 20.0, 90.0)
	await fire_from(foe)
	var cues := shown_cues()
	var gun: Array = cues.filter(func(c): return c["kind"] == &"gunfire")
	check("enemy gunfire 20 m to the right: a gunfire mark points right (90 deg +/- 15)", gun.size() == 1 and absf(gun[0]["angle_deg"] - 90.0) <= 15.0, str(cues))
	clear_cues()
	var feet := foe.get_node_or_null("CharacterModel/Footsteps")
	put_at(foe, 5.0, 180.0)
	if feet:
		feet.stepped.emit(&"wood", foe.global_position)
	await frames(1)
	cues = shown_cues()
	check("an enemy's footstep 5 m behind: a footstep mark points behind (180 deg +/- 15), and looks unlike gunfire",
		cues.size() == 1 and cues[0]["kind"] == &"footstep" and absf(absf(cues[0]["angle_deg"]) - 180.0) <= 15.0, str(cues))
	clear_cues()
	put_at(mate, 10.0, -90.0)
	await fire_from(mate)
	await fire_from(p)
	check("a mate's gunfire and the player's own make no mark", shown_cues().is_empty(), str(shown_cues()))

	# never past the sound's own hearing range, read from the audio code
	if C == null:
		check("every mark stays inside its sound's own hearing range", false, "no SoundCues")
		await unboot()
		return
	var voice: AudioStreamPlayer3D = C._voice_of(foe)
	var ranges := {}
	for surface: StringName in Footsteps.STREAMS:
		ranges[surface] = C.step_range_m(surface, voice)
		metric("hearing_range_step_%s_m" % surface, ranges[surface])
	for weapon in foe.weapons:
		metric("hearing_range_gun_%s_m" % weapon.name.to_snake_case(), C.gun_range_m(weapon))
	check("the hearing ranges come from the sounds: wood carries 15-25 m (the audit heard about 20), sand 8-14 m, each under the voice's max_distance",
		ranges.get(&"wood", 0.0) >= 15.0 and ranges.get(&"wood", 0.0) <= 25.0 and ranges.get(&"sand", 0.0) >= 8.0 and ranges.get(&"sand", 0.0) <= 14.0
		and ranges.values().all(func(r): return r > 0.0 and r <= voice.max_distance), str(ranges))
	var leaks := []
	for surface: StringName in ranges:
		for share in [0.9, 1.1]:
			clear_cues()
			put_at(foe, ranges[surface] * share, 45.0)
			feet.stepped.emit(surface, foe.global_position)
			var marked := not shown_cues().is_empty()
			if marked != (share < 1.0):
				leaks.append("%s at %.0f %% of %.1f m: %s" % [surface, share * 100.0, ranges[surface], "marked" if marked else "no mark"])
	for weapon in foe.weapons:
		foe.switch_weapon(foe.weapons.find(weapon))
		await frames(1)
		var reach: float = C.gun_range_m(weapon)
		for share in [0.9, 1.1]:
			clear_cues()
			put_at(foe, reach * share, -30.0)
			await fire_from(foe)
			var marked := not shown_cues().is_empty()
			if marked != (share < 1.0):
				leaks.append("%s at %.0f %% of %.1f m: %s" % [weapon.name, share * 100.0, reach, "marked" if marked else "no mark"])
	check("a sound marks at 90 % of its own hearing range and never at 110 % (every footstep surface, every gun)", leaks.is_empty(), str(leaks))
	var unmeasured := []
	for weapon in foe.weapons:
		var audio := weapon.find_child("ShootAudio", true, false) as AudioStreamPlayer3D
		if audio and audio.stream and not C.loudness_known(audio.stream):
			unmeasured.append(audio.stream.resource_path)
	for surface: StringName in Footsteps.STREAMS:
		for stream: AudioStream in Footsteps.STREAMS[surface]:
			if not C.loudness_known(stream):
				unmeasured.append(stream.resource_path)
	check("every footstep and gunshot sound has a known loudness (its samples, or a measurement in SoundCues)", unmeasured.is_empty(), str(unmeasured))
	# off: nothing
	S.show_sounds = false
	clear_cues()
	put_at(foe, 10.0, 0.0)
	await fire_from(foe)
	check("show sounds off: no mark", shown_cues().is_empty())
	S.reset()
	await unboot()

# ---- 7 volume per bus ----------------------------------------------------------------------

func section_volumes() -> void:
	var layout := load("res://data/audio/bus_layout.tres") as AudioBusLayout
	var design := {}
	for i in range(1, AudioServer.bus_count):
		# a bus the code adds at run time (Radio, Gags: no edit of the shared layout) is not in the layout: it is made
		# at 0 dB, its design level (a float(null) here was a script error that skipped the rest of this section)
		var level = layout.get("bus/%d/volume_db" % i)
		design[str(AudioServer.get_bus_name(i))] = float(level) if level != null else 0.0
	await boot_with({"volume_weapons": 0.25, "volume_ambience": 0.5, "volume_ui": 0.0})
	var weapons_db := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Weapons"))
	var ambience_db := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Ambience"))
	near("a saved Weapons volume of 25 % sits 12 dB under the bus's own level in the mix", weapons_db, design["Weapons"] + linear_to_db(0.25), 0.05, " dB")
	near("a saved Ambience volume of 50 % sits 6 dB under its own level (the ambience stays under the fight)", ambience_db, design["Ambience"] + linear_to_db(0.5), 0.05, " dB")
	check("a volume of 0 mutes its bus", AudioServer.is_bus_mute(AudioServer.get_bus_index("UI")))
	var panel := await open_panel()
	var sliders := []
	for i in range(1, AudioServer.bus_count):
		var slider := control(panel, "Volume" + str(AudioServer.get_bus_name(i))) as HSlider
		if slider:
			sliders.append(slider)
	check("the panel has a volume slider for every bus but Master (Master is the pause menu's Volume)", sliders.size() == AudioServer.bus_count - 1, "%d sliders, %d buses" % [sliders.size(), AudioServer.bus_count])
	var world := control(panel, "VolumeWorld") as HSlider
	if world:
		world.value = 0.5
	near("moving a slider changes its bus at once", AudioServer.get_bus_volume_db(AudioServer.get_bus_index("World")), design["World"] + linear_to_db(0.5), 0.05, " dB")
	await close_panel(panel)
	if S:
		S.reset()
	near("reset puts each bus back on its own level", AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Weapons")), design["Weapons"], 0.05, " dB")
	await unboot()

# ---- 8 what is saved -----------------------------------------------------------------------

func section_saved() -> void:
	await boot_with({})
	var panel := await open_panel()
	var short_rows := []
	if panel:
		for node in panel.find_children("*", "BaseButton", true, false) + panel.find_children("*", "HBoxContainer", true, false):
			if (node as Control).get_combined_minimum_size().y < 48.0 and not (node.get_parent() is HBoxContainer):
				short_rows.append(node.name)
	var phone_row: float = panel.get_script().row_height(460.0, 1170.0 / 720.0, true) if panel else 0.0
	check("every row of the panel is 48 px or taller, and on a 6.1-inch phone (460 dpi) 7.6 mm of glass or more (48 dp)",
		panel != null and short_rows.is_empty() and phone_row / (460.0 / 25.4 / (1170.0 / 720.0)) >= 7.6, "short: %s; phone row %.1f px" % [short_rows, phone_row])
	if panel:
		(control(panel, "ReducedMotion") as CheckButton).button_pressed = true
		(control(panel, "ShowSounds") as CheckButton).button_pressed = true
		(control(panel, "ShakeScale") as HSlider).value = 0.3
		var mode := control(panel, "Mode_aim") as OptionButton
		mode.select(1)
		mode.item_selected.emit(1)
	await close_panel(panel)
	var file := ConfigFile.new()
	file.load(settings_path)
	var expected := {"enemy_cue": true, "colour_preset": "default", "aim_mode": "toggle", "scoreboard_mode": "hold", "orders_mode": "hold",
		"reduced_motion": true, "shake_scale": 0.3, "show_sounds": true, "volume_world": 1.0, "volume_weapons": 1.0, "volume_ui": 1.0, "volume_ambience": 1.0}
	var wrong := []
	for key in expected:
		var value: Variant = file.get_value("access", key, null)
		if value == null or (value is float and absf(value - float(expected[key])) > 0.001) or (not value is float and value != expected[key]):
			wrong.append("%s=%s" % [key, value])
	check("every access setting is saved under [access] with its key, and the file's other sections are kept", wrong.is_empty() and file.get_value("other_lane", "kept", 0) == 42, str(wrong))
	await unboot()
	GameSettings.config_path = settings_path
	await boot(3)
	var p := player()
	p.force_mouse_focus = true
	await frames(2)
	await tap_mouse(MOUSE_BUTTON_RIGHT)
	check("the next match plays by them (aim toggles)", p.is_aiming)
	if S:
		S.reset()
	await unboot()

# ---- 9 the flash gate ------------------------------------------------------------------------

func section_flash_gate() -> void:
	# the meter catches a full-screen flash: 5 a second fails, 2 a second passes
	for hz in [5, 2]:
		var probe := FlashProbe.new()
		var layer := CanvasLayer.new()
		var white := ColorRect.new()
		white.color = Color.WHITE
		white.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		layer.add_child(white)
		root.add_child(layer)
		for i in 120:
			white.visible = (i * hz * 2 / 60) % 2 == 0 # hz on-off cycles a second
			await process_frame
			probe.sample(self)
		layer.queue_free()
		var count := probe.max_flashes_per_second()
		check("the flash meter sees a full-screen white flash %d times a second as %d flashes in a second (%s)" % [hz, hz, "a fail" if hz > FlashProbe.MAX_FLASHES else "a pass"],
			absi(count - hz) <= 1 and (count > FlashProbe.MAX_FLASHES) == (hz > FlashProbe.MAX_FLASHES), "%d" % count)
	# the game's own effects through a fight: full-auto fire against a wall, hits down to low health, bandaging under
	# fire, death, the killcam and the respawn
	await boot_with({})
	var p := player()
	var foe: BaseCharacter = foes()[0]
	place(p, p.global_position, 90.0) # in its camp, facing west, a wall 2.5 m ahead for the muzzle light to light
	p.camera_pivot.rotation.x = 0.0
	await frames(2)
	# and a light: a lamp by the lens blinking 5 times a second fails too
	var lamp := OmniLight3D.new()
	lamp.omni_range = 14.0
	lamp.light_energy = 3.0
	main_node.add_child(lamp)
	var camera := root.get_camera_3d()
	lamp.global_position = camera.global_position - camera.global_transform.basis.z * 2.0
	var lamp_probe := FlashProbe.new()
	for i in 60:
		lamp.visible = (i * 10 / 60) % 2 == 0
		await process_frame
		lamp_probe.sample(self)
	lamp.queue_free()
	check("the flash meter sees a lamp by the lens blinking 5 times a second as more than %d flashes" % FlashProbe.MAX_FLASHES,
		lamp_probe.max_flashes_per_second() > FlashProbe.MAX_FLASHES, "%d; brightest: %s" % [lamp_probe.max_flashes_per_second(), lamp_probe.loudest])
	var probe := FlashProbe.new()
	var face := wall(p.global_position + Vector3(-2.5, 1.0, 0.0), Vector3(0.4, 4.0, 6.0))
	for weapon_index in [0, 1]:
		p.switch_weapon(weapon_index)
		for i in 150:
			p.is_shooting = true
			var weapon := p.current_weapon
			weapon.current_ammo = weapon.stats.magazine_size
			if weapon.can_fire() and (weapon.stats.is_automatic or i % 9 == 0):
				p.attempt_shoot()
			weapon.process_weapon(1.0 / 60.0, true)
			await physics_frame
			probe.sample(self)
	face.queue_free()
	for i in 240:
		if i % 20 == 0 and p.health_component.current_hp > 12.0:
			p.health_component.take_damage(9.0, false, foe, body_point(p))
		if i == 60:
			p.use_bandage()
		await physics_frame
		probe.sample(self)
	p.health_component.take_damage(500.0, false, foe, body_point(p))
	for i in 300:
		await physics_frame
		probe.sample(self)
	gm._respawn(p)
	for i in 60:
		await physics_frame
		probe.sample(self)
	var count := probe.max_flashes_per_second()
	metric("flash_gate_max_per_second", count)
	check("the game's effects never flash the screen more than %d times in a second (WCAG 2.3.1)" % FlashProbe.MAX_FLASHES, count <= FlashProbe.MAX_FLASHES,
		"%d in a second; the brightest frame: %s" % [count, probe.loudest])
	await unboot()

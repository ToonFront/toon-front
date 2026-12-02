extends Node
# playui_camp's probe inside a real client (NetClient adds it: probe=<this file>, the editor binary only). camp=keys: in
# its camp it presses [B], D, [B], sends a packet 1 s and 4 s after that, and watches what the server makes of them.
# camp=forge: outside its camp it sends the pick packet, waits 4 s, then for its next life. One "camp" row each.

var client: NetClient
var out := {}

func _ready() -> void:
	client = get_parent() as NetClient
	_run()

func _role() -> StringName:
	var r := Roles.of(client.player) if client.player and is_instance_valid(client.player) else null
	return r.id if r else &""

func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, true).timeout

func _other(id: StringName) -> StringName:
	return Roles.ORDER[wrapi(Roles.ORDER.find(id) + 1, 0, Roles.ORDER.size())]

func _press(action: StringName) -> void:
	for down: bool in [true, false]:
		var e := (InputMap.action_get_events(action).filter(func(x: InputEvent) -> bool: return x is InputEventKey)[0] as InputEventKey).duplicate() as InputEventKey
		if e.keycode == KEY_NONE:
			e.keycode = e.physical_keycode
		e.pressed = down
		Input.parse_input_event(e)
		await _wait(0.08)

func _from_base() -> float:
	var d := client.player.global_position - client.gm.base_position(client.player.team)
	return Vector2(d.x, d.z).length()

func _run() -> void:
	while client.gm == null or not is_instance_valid(client.gm) or client.player == null or _role() == &"" or client.player.health_component.is_dead:
		await _wait(0.1)
	await _wait(3.0)
	out = {"event": "camp", "start": _role(), "from_base": _from_base()}
	if str(client.options.get("camp", "")) == "forge":
		await _forge()
	else:
		await _keys()
	client._report(out)

func _forge() -> void:
	out["want"] = _other(_role())
	RoleNet.send_pick(get_tree(), Roles.def(out["want"]))
	await _wait(4.0)
	out["after"] = _role()
	while not client.player.health_component.is_dead: # the server's test_kill
		await _wait(0.1)
	while client.player.health_component.is_dead:
		await _wait(0.1)
	await _wait(1.5)
	out["next_life"] = _role()

func _keys() -> void:
	var hud := client.gm.get_parent().get_node("HUD")
	out["hint"] = ""
	for l: Label in hud.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.text.contains("Change role"):
			out["hint"] = l.text
	out["want1"] = _other(_role())
	await _press(&"role_menu")
	await _press(&"move_right")
	var yaw := client.player.rotation.y
	var t0 := Time.get_ticks_msec()
	_press(&"role_menu")
	while _role() != out["want1"] and Time.get_ticks_msec() - t0 < 2000:
		await get_tree().physics_frame
	out["first_s"] = (Time.get_ticks_msec() - t0) / 1000.0
	out["first"] = _role()
	var low := 9999
	var high := -1
	for i in 48: # the second after the change: the own magazine
		await get_tree().physics_frame
		low = mini(low, client.player.current_weapon.current_ammo)
		high = maxi(high, client.player.current_weapon.current_ammo)
	out["yaw_moved"] = angle_difference(yaw, client.player.rotation.y)
	out.merge({"ammo_low": low, "ammo_high": high, "magazine": client.player.current_weapon.stats.magazine_size, "from_base": _from_base(),
		"hp": client.player.health_component.current_hp, "max_hp": client.player.health_component.max_hp}, true)
	RoleNet.send_pick(get_tree(), Roles.def(_other(_role())))
	await _wait(1.0)
	out["second"] = _role()
	await _wait(3.0)
	out["want3"] = &"sapper" if _role() != &"sapper" else &"boarder" # the least magazine: the old gun's count is above it
	RoleNet.send_pick(get_tree(), Roles.def(out["want3"]))
	var t3 := Time.get_ticks_msec()
	while _role() != out["want3"] and Time.get_ticks_msec() - t3 < 2000:
		await get_tree().physics_frame
	out["third"] = _role()
	var low3 := 9999
	for i in 60:
		await get_tree().physics_frame
		low3 = mini(low3, client.player.current_weapon.current_ammo)
	out.merge({"ammo3_low": low3, "magazine3": client.player.current_weapon.stats.magazine_size}, true)

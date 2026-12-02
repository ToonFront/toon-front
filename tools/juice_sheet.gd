extends "res://tests/lib/test_case.gd"
# Frames for the juice LOOK sheet (lane juice): a body hit and a headshot at 30 m (the numbers), a hit from the left
# (the direction mark), a keg blast at 4 m (the flash), the third kill (the banner), the death card, and the flinch at
# 20 m (plate, rest, peak; tools/juice_sheet.py measures the move on the pixels). A headless engine draws nothing:
#
#   dbus-run-session -- mutter --headless --wayland --virtual-monitor 1920x1080 --wayland-display juice-shots -- \
#     sh -c 'env -u WAYLAND_DISPLAY TF_NO_PUBLIC_SERVER=1 timeout 600 godot --display-driver x11 --fullscreen \
#       --fixed-fps 60 --path . --script tools/juice_sheet.gd -- out=/abs/dir tag=after'
#
# It runs on the base too (no juice layer): the "before" tiles.

const GAP_S: float = 2.5

var out := ""
var tag := ""

func run() -> void:
	timeout_sec = 600.0
	out = str(arg("out", ProjectSettings.globalize_path("user://juice_sheet")))
	tag = str(arg("tag", "shot"))
	DirAccess.make_dir_recursive_absolute(out)
	await boot(4)
	await freeze_ai()
	var p := player()
	var hud: HUD = main_node.get_node("HUD")
	var juice: Node = hud.get("juice")
	var foes: Array = team_units(BaseCharacter.Team.RED if p.team == BaseCharacter.Team.BLUE else BaseCharacter.Team.BLUE)
	var foe: BaseCharacter = foes[0]
	place(p, Vector3(-20, 0.1, -25), -90.0)
	var f := -p.global_transform.basis.z
	var r := p.global_transform.basis.x
	print("WINDOW %s canvas %s" % [str(root.get_texture().get_size()), str(root.get_visible_rect().size)])
	# numbers at 30 m
	place(foe, p.global_position + f * 30.0 + r * CameraRig.SHOULDER.x, rad_to_deg(yaw_towards(p.global_position + f * 30.0, p.global_position)))
	await sim_seconds(1.0)
	aim_at(p, body_point(foe))
	await sim_seconds(0.3)
	for head: bool in [false, true]:
		foe.health_component.reset()
		hud.show_hit_marker(head)
		foe.health_component.take_damage(14.0 if head else 9.0, head, p, head_point(foe) if head else body_point(foe))
		await frames(9)
		await _shot("headshot" if head else "hit")
		await sim_seconds(GAP_S)
	# the direction mark: a foe 15 m to the left hits the player
	var side: BaseCharacter = foes[1]
	place(side, p.global_position - r * 15.0 + f * 3.0)
	await frames(3)
	p.health_component.take_damage(9.0, false, side, body_point(p))
	await frames(12)
	await _shot("direction")
	p.health_component.reset()
	place(side, Vector3(55, 0, 20))
	await sim_seconds(GAP_S)
	# a keg blast 4 m to the right
	var keg := ArmsKeg.new()
	keg.cosmetic = true
	var at := p.global_position + r * 4.0
	root.add_child(keg)
	keg.burst.emit(at, []) # at once: a shell with no stats frees itself
	CombatFX.for_tree(root.get_tree()).impact(at, Vector3.UP, WeaponBase.Surface.WORLD, true)
	await frames(4)
	await _shot("blast")
	keg.queue_free()
	await sim_seconds(GAP_S)
	# the banner: three kills
	for k in 3:
		var v: BaseCharacter = foes[2 + k]
		place(v, p.global_position + f * 12.0 + r * (k - 1) * 2.0)
		await frames(2)
		v.health_component.take_damage(v.health_component.current_hp, false, p, body_point(v))
		await frames(2)
	await frames(10)
	await _shot("banner")
	await sim_seconds(GAP_S)
	# the death card: a foe the player killed kills the player
	var killer: BaseCharacter = foes[2]
	await sim_seconds(gm.respawn_time_left(killer) + 0.3)
	place(killer, p.global_position + f * 9.0)
	await frames(3)
	p.health_component.take_damage(1000.0, false, killer, body_point(p))
	await sim_seconds(1.2)
	await _shot("card")
	await sim_seconds(gm.respawn_time_left(p) + 0.6)
	# the flinch at 20 m: plate (foe away), rest, then 12 frames after a 12-damage hit; HUD hidden
	p = player()
	place(p, Vector3(-20, 0.1, -25), -90.0)
	f = -p.global_transform.basis.z
	r = p.global_transform.basis.x
	hud.visible = false
	if juice:
		juice.set("visible", false)
	var vf: BaseCharacter = foes[5] if foes.size() > 5 else foes[0]
	var spot := p.global_position + f * 20.0 + r * CameraRig.SHOULDER.x
	place(vf, Vector3(55, 0, 14))
	await sim_seconds(0.6)
	aim_at(p, spot + Vector3.UP * 1.0)
	await sim_seconds(0.4)
	await _shot("flinch_plate")
	place(vf, spot, rad_to_deg(yaw_towards(spot, p.global_position)))
	await sim_seconds(0.8)
	aim_at(p, spot + Vector3.UP * 1.0)
	for i in 6:
		await frames(1)
		await _shot("flinch_idle%d" % i)
	vf.health_component.take_damage(12.0, false, p, body_point(vf))
	for i in 12:
		await frames(1)
		await _shot("flinch_hit%02d" % (i + 1))
	var cam := root.get_viewport().get_camera_3d()
	var feet := cam.unproject_position(spot)
	var top := cam.unproject_position(spot + Vector3.UP * 1.9)
	var k := float(root.get_texture().get_size().y) / root.get_visible_rect().size.y # canvas px -> frame px
	var box := "%d %d %d %d" % [int((feet.x - (feet.y - top.y) * 0.5) * k), int((top.y - (feet.y - top.y) * 0.3) * k), int((feet.x + (feet.y - top.y) * 0.5) * k), int((feet.y + 4.0) * k)]
	print("FLINCH_BOX ", box)
	var fh := FileAccess.open(out.path_join("%s_flinch_box.txt" % tag), FileAccess.WRITE)
	fh.store_string(box)
	check("juice sheet frames taken", true)
	await unboot()

func _shot(state: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("%s_%s.png" % [tag, state]))

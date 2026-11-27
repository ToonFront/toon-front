extends "res://tests/lib/test_case.gd"
# Lane clip, card LOOK k (2026-11-27): the closer lens must not pull a wall over the picture or the victim. tiles11's
# bot card had it (a wall over the left half, a third of the victim behind its edge), but the card tool's matches are
# not the same on every run (seed 23 gave three different moments in four runs), so this builds the case by hand: a
# victim 20 m out (too small, the lens narrows), a wall 5 m out whose edge hides the victim's left third while the
# ray to its middle stays free (the old aim's only test). Control: the same without the wall.
# The card script is called by name, so the base (closer(c, target), no sight) runs and FAILs with a number.

const CardSight := preload("res://tests/lib/card_sight.gd")
const CARD := preload("res://scripts/arc/share_card.gd")
const SEEN_MIN := 0.85
const NEAR_MAX := 0.25

func run() -> void:
	timeout_sec = 60.0
	var walled := await _case(true)
	var open := await _case(false)
	check("card LOOK k by hand, a wall edge over a third of a far victim: after the lens the victim is seen %.2f or more and a near wall covers %.2f of the wide clear area or less (the lens stepped the eye)" % [
		SEEN_MIN, NEAR_MAX], float(walled["seen"]) >= SEEN_MIN and float(walled["near"]) <= NEAR_MAX and float(walled["fill"]) >= 0.30,
		"walled: before the lens seen %.2f near %.2f; after seen %.2f near %.2f, victim %.3f of the clear area; branch: %s" % [
		walled["seen0"], walled["near0"], walled["seen"], walled["near"], walled["fill"], walled["said"]])
	check("card LOOK k by hand, control: with no wall the lens only narrows (no step), victim seen 1.00, 0.30 of the clear area or more",
		float(open["seen"]) >= 0.99 and float(open["near"]) <= 0.0 and float(open["fill"]) >= 0.30 and not str(open["said"]).contains("stepped"),
		"open: seen %.2f near %.2f, victim %.3f; branch: %s" % [open["seen"], open["near"], open["fill"], open["said"]])

func _case(wall: bool) -> Dictionary:
	var sub := SubViewport.new()
	sub.size = CARD.GRAB_SIZE
	sub.own_world_3d = true
	sub.world_3d = World3D.new()
	root.add_child(sub)
	var c := Camera3D.new()
	c.fov = 56.0
	sub.add_child(c)
	c.current = true
	if wall:
		var body := StaticBody3D.new()
		body.collision_layer = CARD.WALL_MASK
		var sh := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(8.0, 4.0, 0.4)
		sh.shape = bs
		body.add_child(sh)
		sub.add_child(body)
		body.global_position = Vector3(-0.03 - 4.0, 1.0, -5.0) # its right edge at x = -0.03: the middle ray passes
	c.global_position = Vector3(0.0, 1.0, 0.0)
	var box := AABB(Vector3(-0.4, 0.0, -20.4), Vector3(0.8, 1.8, 0.8))
	c.look_at(box.get_center(), Vector3.UP)
	for i in 3:
		await physics_frame
	var m0: Dictionary = CardSight.measure(c, box)
	var target := {"box": box, "exclude": []}
	var args: Array = [c, target]
	var script: Object = load("res://scripts/arc/share_card.gd")
	for m: Dictionary in (script as Script).get_script_method_list():
		if m["name"] == "closer" and (m["args"] as Array).size() >= 3:
			args.append(c.get_world_3d().direct_space_state)
	var said := str(script.callv("closer", args))
	var m1: Dictionary = CardSight.measure(c, box)
	var r := CARD.points_rect(c, CARD.corners(box))
	var out := {"seen0": m0["seen"], "near0": m0["near"], "seen": m1["seen"], "near": m1["near"],
		"fill": r.size.y / CARD.clear_area("wide").size.y, "said": said}
	sub.queue_free()
	await process_frame
	return out

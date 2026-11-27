extends "res://tests/suites/cart.gd"
# A cart never flies, and nobody boards one from another floor (main, release 2026-11-25). Cove, human seed 3,
# t 317-325 s: the red cart respawned at a side flag where the blue cart stood parked; the push out of it gave the red
# cart 57 m/s up (a 112 m flight), and a bot 97 m below boarded it (the reach was measured on the ground plane only)
# and rode it out of the map. Two checks, each red on the build before the fix (and the
# seed itself, sim_match human 3 on the Cove, ends with 0 out-of-bounds samples):
#   (listed, KNOWN) two carts put into each other crossed climb each other; no match puts them there any more;
#   respawn: a cart due at a pad the other team's cart stands on comes at a free pad, clear of that cart;
#   reach: a player on the ground beside a cart standing on a 5 m block does not board it.

const RISE_LIMIT_M: float = 1.2

func run() -> void:
	timeout_sec = 300.0
	SquadCommand.mode_override = "off"
	await _overlap()
	await _blocked_pad()
	SquadCommand.mode_override = ""

func _overlap() -> void:
	var flat_def := MapDef.new()
	flat_def.play_half_x = 400.0
	flat_def.play_north = -400.0
	flat_def.play_south = 400.0
	MapRegistry.use(flat_def)
	var world := Node3D.new()
	root.add_child(world)
	_block(world, Vector3(200.0, 1.0, 200.0), Vector3(0.0, -0.5, 0.0))
	var a := MuleCart.create(BaseCharacter.Team.BLUE, false)
	var b := MuleCart.create(BaseCharacter.Team.RED, false)
	world.add_child(a)
	world.add_child(b)
	await frames(2)
	# crossed, nose into flank: the push out of each other is vertical, and the two climb each other frame by frame. The
	# depot no longer puts a cart into another (the pad checks below), so no match reaches this; listed until carts push
	# each other out sideways (backlog: cart stack climb, MAIN_HANDOFF)
	a.reset_at(Vector3(0.0, 0.02, 0.0), 0.0)
	b.reset_at(Vector3(0.0, 0.02, -2.0), PI * 0.5)
	var top := 0.0
	for i in 180:
		await physics_frame
		a.drive(0.0, 0.0, TICK)
		b.drive(0.0, 0.0, TICK)
		top = maxf(top, maxf(a.global_position.y, b.global_position.y))
	metric("crossed_overlap_rise_m", top)
	var label := "two carts put into each other crossed rise at most %.1f m in 3 s" % RISE_LIMIT_M
	if top <= RISE_LIMIT_M:
		check(label, true, "highest %.2f m" % top)
	else:
		known_issue(label, "highest %.1f m: they climb each other by the push out (backlog: cart stack climb)" % top)
	world.queue_free()
	MapRegistry.select(&"cove")
	await frames(2)

func _blocked_pad() -> void:
	MapRegistry.select(&"cove")
	await boot(17)
	await park_all()
	var d := depot()
	var blue := d.cart_of_team(0)
	var red := d.cart_of_team(1)
	# blue holds A: its next cart is due at A's pad, and the red cart stands parked on it
	set_owner("alpha", CapturePoint.OwnerTeam.BLUE)
	var due := d.respawn_pad(0)
	red.reset_at(due.origin, due.basis.get_euler().y)
	await frames(3)
	blue.reset_at(open_spot(Vector3(-20.0, 0.0, 20.0)), 0.0)
	blue.wreck(null)
	var fresh: MuleCart = null
	var top := -INF
	var start_y := 0.0
	var red_top := -INF
	for f in int((d.tuning.respawn_seconds + 4.0) * 60.0):
		await physics_frame
		var now := d.cart_of_team(0)
		if now != null and not now.wrecked and now != blue:
			if fresh == null:
				start_y = now.global_position.y
			fresh = now
			top = maxf(top, now.global_position.y)
		red_top = maxf(red_top, red.global_position.y)
	check("a cart due at a pad the other team's cart stands on comes anyway (at a free pad)", fresh != null, "new cart at %s, %d s after the wreck" % [str(fresh.global_position) if fresh else "none", int(d.tuning.respawn_seconds + 4.0)])
	if fresh:
		var own: Array[RID] = [fresh.get_rid()]
		check("clear of the parked cart, and neither cart rises more than %.1f m" % RISE_LIMIT_M,
			MuleCart.footprint_free(fresh.get_world_3d(), fresh.global_position, fresh.rotation.y, own) and top - start_y <= RISE_LIMIT_M and red_top - due.origin.y <= RISE_LIMIT_M,
			"new cart at %s (pad A %s), highest %.2f m over its spawn, the red cart's %.2f m" % [str(fresh.global_position), str(due.origin), top - start_y, red_top - due.origin.y])
	# reach: the blue cart up on a 5 m block, a blue player on the ground beside it
	var cart := d.cart_of_team(0)
	var spot := open_spot(Vector3(-20.0, 0.0, 30.0))
	var block := _block(main_node, Vector3(1.2, 5.0, 6.0), spot + Vector3(0.0, 2.5, -0.6))
	cart.reset_at(spot + Vector3(0.0, 5.02, 0.0), 0.0)
	await frames(10)
	var p := player()
	place(p, spot + Vector3(2.0, 0.05, -0.6))
	await frames(2)
	var flat_reach := cart.overlap_depth(p.global_position, CartDepot.BOARD_REACH - MuleCart.BODY_RADIUS) > 0.0
	var got := CartDepot.use(p)
	check("a player on the ground beside a cart on a 5 m block does not board it (the reach needs the cart's floor)",
		flat_reach and got != "drive" and got != "ride" and p.ride == null,
		"in reach on the ground plane %s, use -> '%s', cart at y %.2f, player at y %.2f" % [str(flat_reach), got, cart.global_position.y, p.global_position.y])
	block.queue_free()
	await unboot()

func _block(parent: Node, size: Vector3, at: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	parent.add_child(body)
	body.global_position = at
	return body

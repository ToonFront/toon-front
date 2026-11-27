extends "res://tests/lib/test_case.gd"
# One check per leak fixed in game code by feature leaks (2026-11-25). Each drives the real code path in a loop well past
# what one match does and asserts the container stays bounded, or that the objects are freed. Each one fails on the
# base build (e5c3a5b) and prints what it drove, so a PASS shows its subject ran.
#   toon_kit: ToonKit._converted keyed on a source's instance id grew one entry per per-unit material copy
#   transport: a server's NetTransport.stats kept one row per connection after it closed
#   review: ReviewQueue.closed kept every row of every match; _wired kept every old unit's and weapon's id
#   room_info: RoomInfo._askers kept one key per reconnect of the room host's status socket
#   pred_err: NetClient.stats.pred_err kept every acknowledged command for the whole stay in a room
#   cart_err: CartView.err kept every acknowledged command of one drive (copied and sorted every second)
#   predicted_lost: NetClient._predicted kept one entry a physics tick while no ack came (a lost server: lane websoak)
#   sea_loop: MapRoot made a copy of the sea loop each match; on the web each copy is one more AudioBuffer kept
#   own_view: an own-view outline copy and its source held each other in their metas, so neither was ever freed

const Fakes := preload("res://tests/lib/leak_fakes.gd")

func run() -> void:
	timeout_sec = 120.0
	_toon_kit()
	_transport()
	_review()
	_room_info()
	await boot(3)
	_pred_err()
	_cart_err()
	_predicted_lost()
	_sea_loop()
	await _lean_tweens()
	await _own_view()

func _toon_kit() -> void:
	var before := ToonKit._converted.size()
	var look := {"rim": 0.3, "boost": 1.1}
	var made: Dictionary = {}
	for i in 50: # one copy of one material a unit, as role_look converts each unit's own mesh material
		var source := StandardMaterial3D.new()
		source.albedo_color = Color(0.8, 0.4, 0.2)
		made[ToonKit.from_material(source, look)] = true
	var grew := ToonKit._converted.size() - before
	check("toon_kit: 50 equal per-unit sources add at most one cached material", grew <= 1, "the cache grew by %d (base: 50)" % grew)
	check("toon_kit: equal sources share one material (batching kept)", made.size() == 1, "%d distinct materials" % made.size())
	var other := StandardMaterial3D.new()
	other.albedo_color = Color(0.1, 0.2, 0.9)
	var blue := ToonKit.from_material(other, look)
	check("toon_kit: a different colour still gets its own material", not made.has(blue))
	var tex := ImageTexture.create_from_image(Image.create(2, 2, false, Image.FORMAT_RGB8))
	var textured := StandardMaterial3D.new()
	textured.albedo_color = Color(0.8, 0.4, 0.2)
	textured.albedo_texture = tex
	var with_tex := ToonKit.from_material(textured, look)
	check("toon_kit: a different texture still gets its own material", not made.has(with_tex) and with_tex.get_shader_parameter("albedo_tex") == tex)
	check("toon_kit: a different look still gets its own material", not made.has(ToonKit.from_material(other, {"rim": 0.0})) and ToonKit.from_material(other, {"rim": 0.0}) != blue)

func _transport() -> void:
	var server := NetTransport.new()
	server.is_server = true
	for peer in range(100, 160): # 60 connections that came and went
		server._count(peer, "recv", 40, false)
		server._count(peer, "sent", 400, false)
	var had := server.stats.size()
	for peer in range(100, 130):
		server._on_peer_disconnected(peer)
	for peer in range(130, 160):
		server.kick(peer)
	check("transport: a server drops a peer's stats row when it leaves or is kicked", had == 60 and server.stats.is_empty(),
		"%d rows while connected, %d after 30 left and 30 were kicked (base: 60)" % [had, server.stats.size()])
	var client := NetTransport.new()
	client._count(NetTransport.SERVER_PEER, "recv", 40, false)
	client._on_peer_disconnected(NetTransport.SERVER_PEER)
	check("transport: a client keeps its server row after the close (its leave report reads it)", client.stats.has(NetTransport.SERVER_PEER))

func _review() -> void:
	var srv: Node = Fakes.new()
	var review := ReviewQueue.new()
	review.server = srv
	var matches := 300
	for m in matches:
		for seat in 10:
			review.rows["%d:%d" % [seat, m]] = {"seat": seat, "name": "u%d" % seat, "human": false, "shots": 10, "hits": 3, "heads": 1, "decoys": 0, "turned": 0, "match_id": m}
		review.close_match()
	var newest: Dictionary = review.closed.back() if not review.closed.is_empty() else {}
	check("review: closed rows stay at or under 2000 after %d matches of 10 seats" % matches,
		review.closed.size() <= 2000 and int(newest.get("match_id", -1)) == matches - 1,
		"%d rows kept, newest from match %d (base: %d)" % [review.closed.size(), int(newest.get("match_id", -1)), matches * 10])
	var gm_a := GameManager.new()
	var gm_b := GameManager.new()
	srv._gm = gm_a
	review._bind()
	for i in 120: # the ids of match A's units and weapons
		review._wired[100000 + i] = true
	var wired_a := review._wired.size()
	srv._gm = gm_b
	review._bind()
	check("review: a new match drops the old match's wired ids", wired_a == 120 and review._wired.is_empty(),
		"%d ids in match A, %d once match B binds (base: 120)" % [wired_a, review._wired.size()])
	review.free()
	srv.free()
	gm_a.free()
	gm_b.free()

func _room_info() -> void:
	var server := NetServer.new()
	var info := RoomInfo.of(server)
	for peer in range(500, 560): # the room host's status socket reconnects 60 times; one connection at a time
		var c := NetServer.Client.new()
		c.peer = peer
		server.clients.clear()
		server.clients[peer] = c
		info.on_ask(c)
	check("room_info: askers keep only connected peers after 60 reconnects", info._askers.size() <= 1 and info._askers.has(559),
		"%d keys (base: 60)" % info._askers.size())
	server.free()

func _pred_err() -> void:
	var p := player()
	if not check("pred_err: the booted game has a local player", p != null):
		return
	var client := NetClient.new()
	client.player = p
	client._placed[client.seat] = true
	var n := 25000 # about 21 minutes of acknowledged commands at 20 a second
	for ack in range(1, n + 1):
		client._predicted[ack] = {"pos": p.global_position, "weapon": -1, "ammo": 0}
		var u := {"bits": NetProtocol.U_ALIVE, "pos": p.global_position, "yaw": p.rotation.y, "hp": p.health_component.current_hp}
		var own := {"bandage_cd": 0.0, "blazing_cd": 0.0, "blazing_left": 0.0, "respawn_left": 0.0, "weapon": -2, "ammo": []}
		client._own(u, own, ack)
	var kept: int = client.stats.pred_err.size()
	check("pred_err: the client keeps at most 20000 prediction errors", client._acked == n and kept >= 10000 and kept <= 20000,
		"%d acks applied, %d errors kept (base: %d)" % [client._acked, kept, n])
	client.free()

## The server is gone (no snapshot, so no ack): the client goes on predicting its own player each tick. Before the
## cap one entry a tick stayed (a dead online tab grew its wasm heap 4.7 MB a minute for 29 minutes).
func _predicted_lost() -> void:
	var p := player()
	if not check("predicted_lost: the booted game has a local player", p != null):
		return
	var start := p.global_position
	var client := NetClient.new()
	client.player = p
	client.seat = 0
	client._latest_tick = 0
	client._placed[0] = true
	var n := 6000 # 100 s of physics ticks at 60 Hz with no ack
	for i in n:
		client._player_tick(1.0 / 60.0)
	var kept: int = client._predicted.size()
	check("predicted_lost: with no ack the client keeps at most 600 predictions (10 s)", client._seq == n and kept > 0 and kept <= 600,
		"%d ticks predicted, %d kept (base: one a tick)" % [client._seq, kept])
	p.global_position = start
	p.velocity = Vector3.ZERO
	client.free()

func _sea_loop() -> void:
	var on_bus: Array = main_node.find_children("*", "AudioStreamPlayer", true, false).filter(
		func(a: AudioStreamPlayer) -> bool: return a.bus == &"Ambience" and a.stream is AudioStreamWAV)
	var shared := on_bus.filter(func(a: AudioStreamPlayer) -> bool: return a.stream == MapRoot.SEA_LOOP)
	check("sea_loop: the map's ambience plays the one preloaded sea loop, not a copy a match", on_bus.size() == 1 and shared.size() == 1,
		"%d looping ambience players, %d on the preloaded stream" % [on_bus.size(), shared.size()])

func _cart_err() -> void:
	var p := player()
	if p == null:
		return
	var fake: Object = Fakes.client_of(p)
	var cart := MuleCart.new()
	cart.cart_id = 7
	var view := CartNet.CartView.new()
	view.client = fake
	view.newest[7] = {"pos": Vector3.ZERO, "yaw": 0.0, "speed": 0.0, "vy": 0.0, "flags": 0}
	var was = p.ride
	p.ride = cart
	var n := 6000 # one drive of 100 s at 60 acks a second
	for ack in range(1, n + 1):
		fake._own_pending = [{}, {}, ack]
		fake._predicted[ack] = {"pos": Vector3(0.0, 0.0, 0.01)}
		view._physics_process(TICK)
	p.ride = was
	check("cart_err: one drive keeps at most 4000 errors", view.measured_ack == n and view.err.size() <= 4000 and view.err.size() >= 2000,
		"%d acks measured, %d kept (base: %d)" % [view.measured_ack, view.err.size(), n])
	view.free()
	cart.free()

## The server room's objects grew ~1.9 a second through every match (agent 5, census .runs/sR_census.log: +117 processed
## tweens in 300 s, no reachable holder). net_server._lean disables each unit's visual and the HUD; a tween bound to a
## node that cannot process is never stepped, so Godot 4.3 never drops it from the tree's list, killed or not. Each
## death (character_visual._on_died), and each hit and kill of seat 0 (HUD markers), made one until the scene reloaded.
## The lean flags (visual.silent, NetServer.lean) are what _lean sets; can_process() is also false while paused.
func _lean_tweens() -> void:
	var p := player()
	var hud: Node = main_node.get_node_or_null("HUD") if main_node else null
	if not check("lean_tweens: the booted game has a unit with a visual and a HUD", p != null and p.visual != null and hud != null):
		return
	var v: Node = p.visual
	var modes := [v.process_mode, hud.process_mode]
	v.process_mode = Node.PROCESS_MODE_DISABLED # as net_server._lean leaves them
	hud.process_mode = Node.PROCESS_MODE_DISABLED
	v.silent = true
	NetServer.lean = true
	var n := 20
	var paths := {
		"a unit's death (character_visual._on_died)": func() -> void:
			v._on_died(null)
			v._on_respawned(),
		"a hit marker (hit_marker.gd flash)": func() -> void: hud.hit_marker.flash(false),
		"a kill marker (kill_marker.gd flash)": func() -> void: hud.kill_marker.flash(),
		"a HUD line (hud.gd announce)": func() -> void: hud.announce("lean"),
	}
	var grew := {}
	for what: String in paths:
		await frames(3)
		var before := get_processed_tweens().size()
		for i in n:
			paths[what].call()
			await frames(1)
		await frames(3)
		grew[what] = get_processed_tweens().size() - before
	NetServer.lean = false
	v.silent = false
	v.process_mode = modes[0]
	hud.process_mode = modes[1]
	for what: String in grew:
		if what.contains("hud.gd"):
			metric("lean_tweens_hud_announce", grew[what])
		check("lean_tweens: %d of %s on a lean server leave no tween behind" % [n, what], grew[what] <= 0, "processed tweens %+d" % grew[what])

func _own_view() -> void:
	await sim_seconds(1.5) # OwnView adopts the own meshes' materials twice a second
	var refs := _outline_refs()
	if not check("own_view: the own gun or prop carries an outline copy", refs.size() >= 2, "%d copies" % (refs.size() / 2)):
		return
	await unboot()
	await frames(10)
	var alive := refs.filter(func(r: WeakRef) -> bool: return r.get_ref() != null).size()
	check("own_view: outline copies and their sources are freed with the unit", alive == 0,
		"%d of %d still alive after unboot (base: all)" % [alive, refs.size()])

# Weak refs only: a local that holds a material would keep it alive past unboot
func _outline_refs() -> Array:
	var refs: Array = []
	for node in player().find_children("*", "MeshInstance3D", true, false):
		var copy := (node as MeshInstance3D).material_overlay
		if copy and copy.has_meta(&"own_src"):
			var held: Variant = copy.get_meta(&"own_src")
			refs.append(weakref(copy))
			refs.append(weakref(held.get_ref() if held is WeakRef else held))
	return refs

class_name SiegeView
extends Node
# What a siege player sees of the run (M8): a banner with the tier, the round, the wave and its clock, the crew's pot
# and revives; the shop's list in a break (F1-F5 buy the next level); a ring on the boat zone while the crew votes to
# sail. Online the snapshot's events feed it (SiegeNet.client_event: a client fields no siege of its own); offline it
# reads the mode itself every frame (`mode`, set by HarbourSiegeMode).

const PHASES: Array[String] = ["Landing", "Wave", "Break", "Vote", "Over"]
const TEXT := Color(1.0, 0.97, 0.9) # the HUD's announce colour (hud.gd)
const RING_W := 0.25

var client: Node = null # the NetClient (online)
var mode: HarbourSiegeMode = null # offline
## The last EV_RUN row; the carriers and the downed of the same snapshot, by seat
var run: Dictionary = {}
var carriers: Dictionary = {}
var downed: Dictionary = {}

var _banner: Label = null
var _shop: Label = null
var _ring: MeshInstance3D = null
var _buy_sent: bool = false
var _report_in: float = 0.0

static func of(net_client: Node) -> SiegeView:
	var view := net_client.get_node_or_null("SiegeView") as SiegeView
	if view == null:
		view = SiegeView.new()
		view.name = "SiegeView"
		view.client = net_client
		net_client.add_child(view)
	return view

func _ready() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_banner = Label.new()
	_banner.position = Vector2(20.0, 152.0) # under the minimap, in two lines: the top middle is the tickets' and the announcer's
	_banner.add_theme_color_override("font_color", TEXT)
	layer.add_child(_banner)
	_shop = Label.new()
	_shop.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	_shop.position.x = 24.0
	_shop.add_theme_color_override("font_color", TEXT)
	_shop.visible = false
	layer.add_child(_shop)
	_ring = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = HarbourSiegeMode.BOAT_RADIUS - RING_W
	torus.outer_radius = HarbourSiegeMode.BOAT_RADIUS + RING_W
	_ring.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.albedo_color = TeamPalette.color(BaseCharacter.Team.BLUE) # the crew's colour: their way home
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring.material_override = mat
	_ring.visible = false
	add_child(_ring) # under a plain Node, its transform is the world's
	_ring.position = HarbourSiegeMode.BOAT_ZONE + Vector3(0.0, 0.15, 0.0)

## One event of a snapshot: the run row comes first and starts the snapshot's lists
func take(e: Dictionary) -> void:
	match int(e.type):
		SiegeNet.EV_RUN:
			run = e
			carriers = {}
			downed = {}
		SiegeNet.EV_CARRIER:
			carriers[int(e.seat)] = e
		SiegeNet.EV_DOWN:
			downed[int(e.seat)] = e

func shop_open() -> bool:
	return not run.is_empty() and int(run.phase) in [SiegeRun.Phase.BREAK, SiegeRun.Phase.VOTE]

func _process(delta: float) -> void:
	if mode and mode.run:
		take(SiegeNet.run_event(mode))
	if run.is_empty():
		return
	_banner.text = banner_text(run).replace("  |  Salvage", "\nSalvage")
	_shop.visible = shop_open()
	if _shop.visible:
		_shop.text = shop_text(run)
	_ring.visible = int(run.phase) == SiegeRun.Phase.VOTE
	if client:
		_client_test(delta)

static func banner_text(r: Dictionary) -> String:
	var p := int(r.phase)
	var phase: String = ("Wave %d" % int(r.wave)) if p == SiegeRun.Phase.WAVE else (PHASES[p] if p < PHASES.size() else "")
	var t := int(r.tier)
	var tier: String = str(SiegeTuning.TIERS[t]).capitalize() if t >= 0 and t < SiegeTuning.TIERS.size() else ""
	var left := maxi(0, ceili(float(r.left))) if is_finite(float(r.left)) else -1
	var clock := "  %d:%02d" % [left / 60, left % 60] if left >= 0 else ""
	return "%s  |  Round %d  %s%s  |  Salvage %d  |  Revives %d" % [tier, int(r.round), phase, clock, int(r.pot), int(r.revives)]

static func shop_text(r: Dictionary) -> String:
	var lines: Array[String] = ["Shop: salvage %d" % int(r.pot)]
	for i in SiegeShop.ITEMS.size():
		var item: Dictionary = SiegeShop.ITEMS[i]
		var costs: Array = item.costs
		var lv := int(r.levels[i]) if i < r.levels.size() else 0
		var price: String = "bought out" if lv >= costs.size() else "%d" % int(costs[lv])
		lines.append("F%d  %s (%s)  %d/%d  %s" % [i + 1, item.name, item.what, lv, costs.size(), price])
	return "\n".join(lines)

func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or not shop_open():
		return
	var i := int(key.keycode) - KEY_F1
	if i >= 0 and i < SiegeShop.ITEMS.size():
		buy(i)
		get_viewport().set_input_as_handled()

## Buys the next level of shop item `i`: online the server decides (packet BUY), offline the mode's shop
func buy(i: int) -> void:
	if client:
		client.transport.send(NetTransport.SERVER_PEER, SiegeNet.buy_packet(i))
	elif mode:
		SiegeShop.buy(mode, SiegeShop.ITEMS[i].id)

## The siege_net check: twice a second what the client sees; with siege_test=buy, item 0 bought at the first break
func _client_test(delta: float) -> void:
	if str(client.options.get("siege_test", "")) == "buy" and not _buy_sent and shop_open():
		_buy_sent = true
		buy(0)
		client._report({"event": "siege_buy_sent", "item": 0})
	_report_in -= delta
	if _report_in <= 0.0:
		_report_in = 0.5
		client._report({"event": "siege_seen", "phase": run.phase, "round": run.round, "wave": run.wave, "left": run.left,
			"pot": run.pot, "revives": run.revives, "tier": run.tier, "levels": run.levels, "banner": _banner.text,
			"carriers": carriers.values().map(func(c: Dictionary) -> Array: return [c.seat, c.step, c.boss, c.flag]),
			"downed": downed.values().map(func(d: Dictionary) -> Array: return [d.seat, d.bleed, d.revive])})

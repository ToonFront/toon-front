class_name SiegeNet
extends RefCounted
# Harbour Siege online (M8; the siege's event block 140-149, LANES.md). The server runs the siege; a client sees it
# through three small state events sent with every snapshot (a lost one is replaced by the next snapshot, so no
# repeats are needed) and buys from the shop with one packet. The client's GameManager fields no units of its own
# (game_manager.gd returns before mode.spawn_units), so the client's view is its own node: SiegeView.
#   EV_RUN     140  event   the run: phase, round, wave, seconds left, the pot, revives left, tier, the shop's levels
#   EV_CARRIER 141  event   a carrier: its seat, its keg's step (bits 0-1) and boss (bit 2), the flag it walks to
#   EV_DOWN    142  event   a downed crew member: its seat, seconds until it bleeds out, revive progress
#   BUY        143  packet  client -> server: a shop item (SiegeShop.ITEMS index), bought in a break

const EV_RUN: int = 140
const EV_CARRIER: int = 141
const EV_DOWN: int = 142
const BUY: int = 143
const NO_FLAG: int = 255
const BOSS_BIT: int = 4

static var _test_step: int = 0 # the server's test switch siege_test=net (below)

# ---- the wire ---------------------------------------------------------------------------------------

static func write_event(buf: StreamPeerBuffer, e: Dictionary) -> void:
	match int(e.type):
		EV_RUN:
			for k: String in ["phase", "round", "wave"]:
				buf.put_u8(clampi(int(e[k]), 0, 255))
			buf.put_u16(clampi(roundi(float(e.left) * 10.0), 0, 65535)) # tenths of a second
			buf.put_u16(clampi(int(e.pot), 0, 65535))
			buf.put_u8(clampi(int(e.revives), 0, 255))
			buf.put_u8(clampi(int(e.tier), 0, 255))
			for lv: int in e.levels: # SiegeShop.ITEMS.size() of them: both ends run the same build
				buf.put_u8(clampi(lv, 0, 255))
		EV_CARRIER:
			buf.put_u8(e.seat)
			buf.put_u8((int(e.step) & 3) | (BOSS_BIT if e.boss else 0))
			buf.put_u8(e.flag)
		EV_DOWN:
			buf.put_u8(e.seat)
			buf.put_u8(clampi(roundi(float(e.bleed) * 4.0), 0, 255)) # quarter seconds: 30 s is 120
			buf.put_u8(clampi(roundi(float(e.revive) * 255.0), 0, 255))

## Reads an event of the block after its type byte into `e`; false: an id of the block this build does not know
static func read_event(buf: StreamPeerBuffer, e: Dictionary) -> bool:
	match int(e.type):
		EV_RUN:
			e["phase"] = buf.get_u8()
			e["round"] = buf.get_u8()
			e["wave"] = buf.get_u8()
			e["left"] = buf.get_u16() / 10.0
			e["pot"] = buf.get_u16()
			e["revives"] = buf.get_u8()
			e["tier"] = buf.get_u8()
			var levels: Array = []
			for i in SiegeShop.ITEMS.size():
				levels.append(buf.get_u8())
			e["levels"] = levels
		EV_CARRIER:
			e["seat"] = buf.get_u8()
			var bits := buf.get_u8()
			e["step"] = bits & 3
			e["boss"] = bits & BOSS_BIT != 0
			e["flag"] = buf.get_u8()
		EV_DOWN:
			e["seat"] = buf.get_u8()
			e["bleed"] = buf.get_u8() / 4.0
			e["revive"] = buf.get_u8() / 255.0
		_:
			return false
	return true

static func buy_packet(index: int) -> PackedByteArray:
	return PackedByteArray([BUY, index])

# ---- the server -------------------------------------------------------------------------------------

static func mode_of(gm: Node) -> HarbourSiegeMode:
	return gm.get("mode") as HarbourSiegeMode if gm else null

## The run as an EV_RUN row (the server sends it; SiegeView offline reads the same row)
static func run_event(m: HarbourSiegeMode) -> Dictionary:
	var r := m.run
	return {"type": EV_RUN, "phase": int(r.phase), "round": r.round_no, "wave": r.wave_no, "left": r.left(),
		"pot": SiegeShop.pot(m), "revives": m.crew_lives.revives_left if m.crew_lives else 0,
		"tier": SiegeTuning.TIERS.find(SiegeTuning.tier()),
		"levels": SiegeShop.ITEMS.map(func(it: Dictionary) -> int: return SiegeShop.level(m, it.id))}

## The siege's events of one snapshot: the run first, then every carrier, then every downed crew member
static func snapshot_events(server: Node) -> Array:
	var m := mode_of(server.get("_gm"))
	if m == null or m.run == null:
		return []
	if str(server.options.get("siege_test", "")) == "net":
		_test(server, m)
	var seats: Array = server.seats
	var out: Array = [run_event(m)]
	for unit in m.pool:
		var keg := SiegeKeg.of(unit)
		var seat := seats.find(unit)
		if keg and seat >= 0 and not unit.health_component.is_dead:
			var flag := m.siege_flags.find(keg.target)
			out.append({"type": EV_CARRIER, "seat": seat, "step": keg.step, "boss": keg.boss, "flag": flag if flag >= 0 else NO_FLAG})
	if m.crew_lives:
		var progress: Dictionary = {} # downed -> revive progress 0-1
		for reviver in m.crew_lives.reviving:
			var row: Array = m.crew_lives.reviving[reviver]
			progress[row[0]] = clampf(float(row[1]) / SiegeCrew.REVIVE_S, 0.0, 1.0)
		for unit in m.crew_lives.downed:
			var seat := seats.find(unit)
			if seat >= 0:
				out.append({"type": EV_DOWN, "seat": seat, "bleed": float(m.crew_lives.downed[unit]), "revive": progress.get(unit, 0.0)})
	return out

## A client bought a shop item (packet BUY): only a crew member's seat, only in a break, only what the pot pays
static func on_buy(server: Node, seat: int, buf: StreamPeerBuffer) -> void:
	var index := buf.get_u8()
	var m := mode_of(server.get("_gm"))
	var seats: Array = server.seats
	if m == null or index >= SiegeShop.ITEMS.size() or seat < 0 or seat >= seats.size() or not m.crew.has(seats[seat]):
		return
	var id: StringName = SiegeShop.ITEMS[index].id
	if SiegeShop.buy(m, id):
		server._report({"event": "siege_bought", "seat": seat, "item": str(id), "level": SiegeShop.level(m, id), "pot": SiegeShop.pot(m)})

## Test switch siege_test=net (the siege_net check): 4 s into wave 1 a crew bot falls; 8 s in, the run skips to its
## first break with 200 salvage in the pot, so a client can buy
static func _test(server: Node, m: HarbourSiegeMode) -> void:
	var r := m.run
	if _test_step == 0 and r.phase == SiegeRun.Phase.WAVE and r.phase_time >= 4.0:
		var held: Array = server.clients.values().map(func(c) -> int: return c.seat)
		for unit: BaseCharacter in m.crew:
			if not held.has(server.seats.find(unit)): # a bot of the crew, not a client's unit
				unit.health_component.take_damage(unit.health_component.current_hp + 1.0, false)
				server._report({"event": "siege_downed", "seat": server.seats.find(unit)})
				break
		_test_step = 1
	elif _test_step == 1 and r.phase_time >= 8.0:
		for i in 12:
			if r.phase == SiegeRun.Phase.BREAK:
				break
			r.next_phase()
		m.salvage_earned += 200
		_test_step = 2
		server._report({"event": "siege_break", "phase": int(r.phase), "pot": SiegeShop.pot(m)})

# ---- the client -------------------------------------------------------------------------------------

static func client_event(client: Node, e: Dictionary, fresh: bool) -> void:
	if fresh:
		SiegeView.of(client).take(e)

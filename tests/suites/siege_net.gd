extends "res://tests/lib/net_case.gd"
# Harbour Siege online (M8; events 140-149, scripts/siege/siege_net.gd). A real server plays a siege (mode=siege) and
# a real client joins its crew. The server's test switch siege_test=net downs a crew bot 4 s into wave 1 and skips
# to the first break 8 s in with 200 salvage in the pot; the client's switch siege_test=buy buys shop item 0 (Iron
# plating, 60) at the first break. The client reports what its SiegeView got twice a second (siege_seen).

const ITEM_PRICE := 60 # SiegeShop.ITEMS[0].costs[0]

func run() -> void:
	timeout_sec = 150.0
	net_setup("siege-net")
	var slot := int(OS.get_environment("TF_SLOT")) if OS.get_environment("TF_SLOT").is_valid_int() else 0
	var port := free_port(9600 + slot * 8, 9607 + slot * 8) # one range a slot: two lanes never meet on a port
	var server := start_server(port, ["mode=siege", "bots=idle", "siege_test=net"])
	await wall_wait(3.0)
	var client := start_client(port, ["name=Mate", "team=blue", "siege_test=buy", "quit_after=60"], "mate")
	var bought := await wait_for(client, func(r: Dictionary) -> bool:
		return r.get("event") == "siege_seen" and int(r.phase) == SiegeRun.Phase.BREAK and int(r.levels[0]) == 1, 75.0)
	var seen := events(client, "siege_seen")
	var in_wave := seen.filter(func(r: Dictionary) -> bool: return int(r.phase) == SiegeRun.Phase.WAVE)
	check("the client sees the run (EV_RUN): round 1, wave 1, the Deckhand tier, the wave's clock running down",
		in_wave.size() >= 2 and int(in_wave[0].round) == 1 and int(in_wave[0].wave) == 1 and int(in_wave[0].tier) == 0
			and float(in_wave.back().left) < float(in_wave[0].left),
		"%d wave rows; first %s" % [in_wave.size(), str(in_wave.slice(0, 1))])
	var with_carrier := seen.filter(func(r: Dictionary) -> bool: return not (r.carriers as Array).is_empty())
	check("the client sees a carrier (EV_CARRIER): its seat, its keg's step, the flag it walks to",
		not with_carrier.is_empty() and (with_carrier[0].carriers as Array).all(func(c: Array) -> bool: return int(c[3]) >= 0 and int(c[3]) <= 2),
		str(with_carrier.slice(0, 1).map(func(r: Dictionary) -> Array: return r.carriers)))
	var downed_ev := events(server, "siege_downed")
	var down_seat := int(downed_ev[0].seat) if not downed_ev.is_empty() else -1
	var bleeds: Array = []
	for r: Dictionary in seen:
		for d: Array in r.downed:
			if int(d[0]) == down_seat:
				bleeds.append(float(d[1]))
	check("the client sees the downed crew member (EV_DOWN) and its bleed-out clock run down from 30 s",
		bleeds.size() >= 2 and bleeds[0] <= 30.0 and bleeds.back() < bleeds[0], "seat %d, bleed %s" % [down_seat, str(bleeds.slice(0, 6))])
	var buys := events(server, "siege_bought")
	var breaks := events(server, "siege_break")
	var pot_at_break := int(breaks[0].pot) if not breaks.is_empty() else -1
	check("the client buys in a break (BUY): the server takes 60 from the pot, the client sees level 1",
		not bought.is_empty() and buys.size() == 1 and str(buys[0].item) == "plating" and int(buys[0].level) == 1
			and int(bought.pot) == pot_at_break - ITEM_PRICE,
		"server %s; pot at the break %d; client %s" % [str(buys), pot_at_break, str(bought)])
	check("the banner reads the run (SiegeView): tier, round, salvage and revives",
		not seen.is_empty() and str(seen.back().banner).contains("Round 1") and str(seen.back().banner).contains("Salvage")
			and str(seen.back().banner).contains("Deckhand"), str(seen.back().banner) if not seen.is_empty() else "no rows")
	await wall_wait(1.0)
	stop_all()
	check_logs_clean()

class_name ClipStyles
extends RefCounted
# How a clip looks and reads, chosen per clip with a seeded random choice, and the batch's variety gate.
# Platforms judge a channel for a template look ("minimal variation across videos"), so every clip varies:
#   camera   follow, eye (the killer's-eye), orbit (low, circling), drone (high pull-back)   ReplayCamera.STYLES
#   hook     number ("3 KILLS IN 4 S"), question, place ("PIER OUTPOST: 3 DOWN"), outcome ("TRIPLE KILL")
#   caption  two or three phrasings of the same facts
#   layout   box, band, outline, tag; its position (vertical: upper or lower band); the text and box colours
# The variety gate (a clip that fails it is not made; the planner takes the next moment):
#   - in one batch no two clips share all of (map, moment kind, camera style)
#   - no hook or caption text is repeated within the batch or the last HISTORY_WINDOW clips (the history file)
# Every text states what the recording shows and names the hero as a bot.

const HOOK_TYPES: Array[String] = ["number", "question", "place", "outcome"]
const LAYOUTS: Array[String] = ["box", "band", "outline", "tag"]
const TEXT_COLOURS: Array[String] = ["gold", "white", "team"]
const BOX_COLOURS: Array[String] = ["ink", "team"]
const HISTORY_WINDOW: int = 30
const MULTI := {2: "DOUBLE KILL", 3: "TRIPLE KILL", 4: "QUAD KILL"}
const WORDS := {2: "two", 3: "three", 4: "four", 5: "five", 6: "six"}
const TEAMS := {0: "Marines", 1: "Smugglers"}

## The flag a moment happened at (or near), or "" when it was out on the flank
static func flag_name(m: Dictionary) -> String:
	var place: String = m.get("place", "")
	return place.trim_prefix("at ").trim_prefix("near ") if place.begins_with("at ") or place.begins_with("near ") else ""

## True when the moment happened at the flag itself (within 9 m), not only near it (within 30 m)
static func at_flag(m: Dictionary) -> bool:
	return String(m.get("place", "")).begins_with("at ")

## Hook text per hook type, for the types this moment can honestly fill. A place hook names the flag plainly only
## when the play was at it; near it, it says "NEAR".
static func hooks(m: Dictionary) -> Dictionary:
	var f := flag_name(m).to_upper()
	var where := ("AT " if at_flag(m) else "NEAR ") + f # "AT PIER OUTPOST" / "NEAR PIER OUTPOST"
	var who := "BOT %s" % String(m["hero_name"]).to_upper()
	var out := {}
	match m["kind"]:
		"multi_kill":
			var n := int(m["count"])
			out = {"number": "%d KILLS IN %d S" % [n, maxi(1, ceili(m["seconds"]))], "question": "CAN %s TAKE ALL %s?" % [who, String(WORDS.get(n, str(n))).to_upper()],
				"outcome": MULTI.get(mini(n, 4), "MULTI KILL")}
			if f != "":
				out["place"] = ("%s: %d DOWN" % [f, n]) if at_flag(m) else ("%d DOWN %s" % [n, where])
		"headshot_streak":
			out = {"number": "%d HEADSHOTS IN A ROW" % m["count"], "question": "HOW MANY HEADSHOTS IN A ROW?", "outcome": "HEADSHOT STREAK"}
			if f != "":
				out["place"] = "HEADSHOTS %s" % where
		"long_range":
			out = {"number": "A %d M KILL" % roundi(m["distance"]), "question": "HOW FAR WAS THAT SHOT?", "outcome": "LONG SHOT"}
			if f != "":
				out["place"] = "LONG SHOT %s" % where
		"low_hp_kill":
			var hp := maxi(1, ceili(m["hp"]))
			out = {"number": "ON %d HP" % hp, "question": "%d HP LEFT. WHO WINS?" % hp, "outcome": "DUEL WON ON %d HP" % hp}
			if f != "":
				out["place"] = "DUEL %s" % where
		"capture_under_fire":
			out = {"number": "%d HITS TAKEN, FLAG TAKEN" % int(m.get("hits_taken", 2)), "question": "CAN %s TAKE %s?" % [who, f if f != "" else "THE FLAG"],
				"outcome": "FLAG TAKEN UNDER FIRE"}
			if f != "":
				out["place"] = "%s UNDER FIRE" % f
		"last_stand":
			out = {"number": "%d KILLS, OUTNUMBERED %d TO 1" % [m["count"], m["outnumbered"]], "question": "CAN ONE BOT HOLD %s?" % (f if f != "" else "THE FLAG"),
				"outcome": "%s HELD" % f if f != "" else "LAST STAND"}
			if f != "":
				out["place"] = "%s: LAST STAND" % f
		"finish":
			out = {"number": "%d TICKETS LEFT" % m["tickets_left"], "outcome": "COMEBACK WIN" if m.get("comeback", false) else "LAST-TICKET WIN",
				"question": "CAN THE %s COME BACK?" % String(TEAMS.get(m["winner"], "?")).to_upper() if m.get("comeback", false) else "WHO TAKES THE LAST TICKETS?"}
	return out

## Two or three phrasings of the caption, each stating only the moment's facts
static func captions(m: Dictionary) -> Array[String]:
	var who := "Bot %s" % m["hero_name"]
	var place: String = m.get("place", "")
	var f := flag_name(m)
	var out: Array[String] = []
	match m["kind"]:
		"multi_kill":
			var n := String(WORDS.get(int(m["count"]), str(m["count"])))
			var s := maxi(1, ceili(m["seconds"]))
			out = ["%s: %s kills in %d seconds %s" % [who, n, s, place], "%s kills in %d seconds %s for %s" % [n.capitalize(), s, place, who]]
			if at_flag(m): # "clears" claims the flag itself: only for play at the flag
				out.append("%s clears %s: %s kills in %d seconds" % [who, f, n, s])
		"headshot_streak":
			out = ["%s: %d headshot kills in a row %s" % [who, m["count"], place], "%d headshots in a row %s from %s" % [m["count"], place, who]]
		"long_range":
			out = ["%s: a kill from %d m with the %s" % [who, roundi(m["distance"]), m["weapon"]], "%d m with the %s: %s finds the target" % [roundi(m["distance"]), m["weapon"], who]]
		"low_hp_kill":
			var hp := maxi(1, ceili(m["hp"]))
			out = ["%s wins a duel on %d hp %s" % [who, hp, place], "%d hp left, and %s still wins the duel %s" % [hp, who, place]]
		"capture_under_fire":
			var at := f if f != "" else "the flag"
			out = ["%s takes %s while under fire" % [who, at], "Under fire, %s takes %s" % [who, at]]
		"last_stand":
			var at := f if f != "" else "the flag"
			out = ["%s holds %s: %d kills, outnumbered %d to 1" % [who, at, m["count"], m["outnumbered"]], "Outnumbered %d to 1, %s holds %s with %d kills" % [m["outnumbered"], who, at, m["count"]]]
		"finish":
			var team := String(TEAMS.get(m["winner"], "?"))
			var trail := (", after trailing by %d" % m["comeback_gap"]) if m.get("comeback", false) else ""
			out = ["The %s win with %d tickets left%s" % [team, m["tickets_left"], trail], "%d tickets left%s: the %s close it out" % [m["tickets_left"], trail, team]]
	if m["kind"] in ["multi_kill", "low_hp_kill", "last_stand"] and int(m.get("headshots", 0)) > 0:
		for i in out.size():
			out[i] += " (%d headshot%s)" % [m["headshots"], "" if m["headshots"] == 1 else "s"]
	return out

static func _key(text: String) -> String:
	return text.strip_edges().to_lower()

## Texts the batch may not use: every hook and caption of the last HISTORY_WINDOW clips in the history
static func used_texts(history: Array) -> Dictionary:
	var used := {}
	for h: Dictionary in history.slice(maxi(0, history.size() - HISTORY_WINDOW)):
		used[_key(h.get("hook", ""))] = true
		used[_key(h.get("caption", ""))] = true
	return used

static func _shuffled(items: Array, rng: RandomNumberGenerator) -> Array:
	var out := items.duplicate()
	for i in range(out.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = out[i]
		out[i] = out[j]
		out[j] = tmp
	return out

# The seeded order, then the least used in the batch first (a stable sort keeps the seeded order among equals)
static func _ranked(items: Array, used_in_batch: Array, rng: RandomNumberGenerator) -> Array:
	var order := _shuffled(items, rng)
	var count := {}
	for u in used_in_batch:
		count[u] = int(count.get(u, 0)) + 1
	var keyed := []
	for i in order.size():
		keyed.append([int(count.get(order[i], 0)), i, order[i]])
	keyed.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0] or (x[0] == y[0] and x[1] < y[1]))
	return keyed.map(func(k: Array) -> Variant: return k[2])

## The style of a clip for moment `m` (its "map" set), or {"rejected": reason} when the variety gate allows none.
## `batch`: the styles already chosen in this batch; `used`: texts already taken (history and batch).
static func choose(m: Dictionary, batch: Array, used: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var taken_cameras := batch.filter(func(b: Dictionary) -> bool: return b["map"] == m["map"] and b["kind"] == m["kind"]).map(func(b: Dictionary) -> String: return b["camera"])
	var hook_text := hooks(m)
	var caption_text := captions(m)
	for camera: String in _ranked(Array(ReplayCamera.STYLES), batch.map(func(b: Dictionary) -> String: return b["camera"]), rng):
		if taken_cameras.has(camera):
			continue
		var hook_type := ""
		for t: String in _ranked(Array(HOOK_TYPES), batch.map(func(b: Dictionary) -> String: return b["hook_type"]), rng):
			if hook_text.has(t) and not used.has(_key(hook_text[t])):
				hook_type = t
				break
		var caption_index := -1
		for i: int in _shuffled(range(caption_text.size()), rng):
			if not used.has(_key(caption_text[i])):
				caption_index = i
				break
		if hook_type == "" or caption_index < 0:
			return {"rejected": "every hook or caption for this moment was used in the last %d clips or this batch" % HISTORY_WINDOW}
		var last: Dictionary = batch[-1] if not batch.is_empty() else {}
		var layout: String = _ranked(Array(LAYOUTS), batch.map(func(b: Dictionary) -> String: return b["layout"]), rng).filter(func(l: String) -> bool: return l != last.get("layout", "")).front()
		var text_colours := _ranked(Array(TEXT_COLOURS), batch.map(func(b: Dictionary) -> String: return b["hook_colour"]), rng)
		var box := String(_shuffled(Array(BOX_COLOURS), rng).front())
		return {"map": m["map"], "kind": m["kind"], "camera": camera, "hook_type": hook_type, "hook": hook_text[hook_type],
			"caption_variant": caption_index, "caption": caption_text[caption_index], "layout": layout,
			"position": "upper" if camera in ["follow", "eye"] else String(_shuffled(["upper", "lower"], rng).front()),
			"hook_colour": text_colours[0], "caption_colour": "white" if text_colours[0] != "white" else "gold",
			"box_colour": box if text_colours[0] != "team" else "ink"}
	return {"rejected": "this batch already has a %s clip on %s in every camera style" % [m["kind"], m["map"]]}

## The variety gate over a finished batch: the reasons it fails ([] = it passes)
static func audit(batch: Array, history_before: Array) -> Array[String]:
	var problems: Array[String] = []
	var used := used_texts(history_before)
	var seen_triples := {}
	var seen_texts := {}
	for b: Dictionary in batch:
		var triple := "%s|%s|%s" % [b["map"], b["kind"], b["camera"]]
		if seen_triples.has(triple):
			problems.append("two clips share map, kind and camera: %s" % triple)
		seen_triples[triple] = true
		for field in ["hook", "caption"]:
			var k := _key(b[field])
			if used.has(k):
				problems.append("%s repeats one of the last %d clips: %s" % [field, HISTORY_WINDOW, b[field]])
			if seen_texts.has(k):
				problems.append("%s repeats within the batch: %s" % [field, b[field]])
			seen_texts[k] = true
	return problems

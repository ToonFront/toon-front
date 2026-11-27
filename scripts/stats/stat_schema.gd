class_name StatSchema
extends RefCounted
# The contract of the anonymous statistics (GAME_DESIGN.md 16.2): every event the game may send, every property it
# may carry, and what each value may be. TelemetryService.track() drops an event that breaks it, so these rules are
# enforced in the game, not only written down:
#   - a value is a bool, a whole number in a range, or a word from a fixed list. The only other words are game data
#     ids (a map id from MapRegistry, a weapon's data file name). No float, no free text, no name, no address.
#   - a place is a 4 m grid cell (cell_x, cell_z = floor(metres / GRID_M)), never a coordinate.
#   - the one id is distinct_id, random, made at the yes and renewed when it is TelemetryService.ID_MAX_DAYS old, so
#     it cannot join more than a week of one device. Return rates come from the device's own counts
#     (DeviceCounters), not from the id.

const GRID_M: float = 4.0

## Upper bounds and the word each bucket sends
const STEP_SECONDS: Array = [[10.0, "0_9"], [30.0, "10_29"], [60.0, "30_59"], [120.0, "60_119"], [300.0, "120_299"], [600.0, "300_599"], [INF, "600_up"]]
const ALIVE_SECONDS: Array = [[10.0, "0_9"], [30.0, "10_29"], [60.0, "30_59"], [120.0, "60_119"], [INF, "120_up"]]
const MARGIN_TICKETS: Array = [[10.0, "0_9"], [30.0, "10_29"], [60.0, "30_59"], [INF, "60_up"]]
## Seconds before the end at which the lead last changed hands ("never": one side led all match)
const LEAD_CHANGE_SECONDS: Array = [[60.0, "under_60"], [180.0, "60_179"], [300.0, "180_299"], [INF, "300_up"]]
const LOAD_SECONDS: Array = [[5.0, "under_5"], [10.0, "5_9"], [20.0, "10_19"], [40.0, "20_39"], [INF, "40_up"]]
const PING_MS: Array = [[50.0, "under_50"], [100.0, "50_99"], [200.0, "100_199"], [INF, "200_up"]]
const RESULTS_SECONDS: Array = [[5.0, "0_4"], [15.0, "5_14"], [30.0, "15_29"], [60.0, "30_59"], [INF, "60_up"]]
## Days since the device's first match: one word a day for the first week (day-1 and day-7 return), then coarse
const DAY_N: Array = [[1.0, "0"], [2.0, "1"], [3.0, "2"], [4.0, "3"], [5.0, "4"], [6.0, "5"], [7.0, "6"], [8.0, "7"], [14.0, "8_13"], [30.0, "14_29"], [INF, "30_up"]]
const LIFETIME_MATCHES: Array = [[2.0, "1"], [3.0, "2"], [6.0, "3_5"], [11.0, "6_10"], [26.0, "11_25"], [51.0, "26_50"], [INF, "51_up"]]
## session_match counts to this and stays there
const SESSION_MATCH_CAP: int = 10

const STEPS: Array[String] = ["loaded", "first_shot", "first_kill", "first_capture", "match_done"]
const RESULTS_CHOICES: Array[String] = ["stay", "home", "leave", "timeout"]
const PLATFORMS: Array[String] = ["windows", "macos", "linux", "freebsd", "netbsd", "openbsd", "bsd", "android", "ios", "web",
	"web_android", "web_ios", "web_macos", "web_windows", "web_linuxbsd"]
const RENDERERS: Array[String] = ["forward_plus", "mobile", "gl_compatibility", "dummy"]
const SCREENS: Array[String] = ["small", "medium", "large"]
const DEVICES: Array[String] = ["phone", "tablet", "desktop"]
const FLAGS: Array[String] = ["a", "b", "c", "d", "e", "f", "g", "h"]
## How a match was joined: the launch's first match (direct, or link: a server address came with it), Play Again on
## Results, or a reload mid-match (the pause menu's Restart, going online or offline)
const JOINED_VIA: Array[String] = ["direct", "link", "play_again", "restart"]

# Value kinds besides a list of words (an Array) and an int range (a Vector2i)
const BOOL := "bool"
const MAP := "map" # an id of MapRegistry
const DATA_ID := "data_id" # a data file's name: lower case, digits and _ (a weapon), or "none"
const STAT_ID := "stat_id" # 32 hex digits: the statistics id
const VOTE_CHOICE := "vote_choice" # an option id of the best-thing question (data/stats/end_vote.tres)
const VOTE_QUESTION := "vote_question" # a question id of the vote, or "none"

## Every property of every event; a key ending in "?" may be left out
static var EVENTS: Dictionary = {
	"session_start": {"renderer": RENDERERS, "platform": PLATFORMS, "touch": BOOL, "screen": SCREENS, "fps": _words(TelemetryService.FPS_BUCKETS)},
	"settings_changed": {"changed": {"each": TelemetryService.SETTING_NAMES}},
	"match_start": {"difficulty": ["easy", "normal", "hard"], "map": MAP, "mode": ["conquest"], "size": Vector2i(1, 16),
		"humans": Vector2i(0, 32), "bots": Vector2i(0, 32), "net": ["offline", "client"],
		"session_match": Vector2i(1, SESSION_MATCH_CAP), "first_session": BOOL, "new_device": BOOL, "first_of_day": BOOL,
		"first_return": BOOL, "day_n": _words(DAY_N), "lifetime_matches": _words(LIFETIME_MATCHES), "arm": DeviceCounters.ARMS,
		"party_size": Vector2i(1, 16), "joined_via": JOINED_VIA},
	"match_end": {"outcome": ["finished", "quit"], "winner": ["blue", "red", "none"], "duration_s": Vector2i(0, 7200),
		"kills": Vector2i(0, 999), "deaths": Vector2i(0, 999), "captures": Vector2i(0, 99), "map": MAP,
		"result": ["win", "loss", "none"], "margin": _words(MARGIN_TICKETS), "lead_change": _words(LEAD_CHANGE_SECONDS) + ["never"],
		"session_match": Vector2i(0, SESSION_MATCH_CAP), "input": ["touch", "pointer"],
		"quit_minute?": Vector2i(0, 120), "quit_state?": ["ahead", "behind", "close"]},
	"first_match_step": {"step": STEPS, "seconds": _words(STEP_SECONDS)},
	"death": {"map": MAP, "cell_x": Vector2i(-128, 128), "cell_z": Vector2i(-128, 128), "weapon": DATA_ID, "killer_is_bot": BOOL,
		"alive": _words(ALIVE_SECONDS), "minute": Vector2i(0, 120)},
	"capture": {"map": MAP, "flag": FLAGS, "contested": BOOL, "minute": Vector2i(0, 120)},
	"fun_vote": {"score": Vector2i(1, 5), "map": MAP, "mode": ["conquest"], "result": ["win", "loss", "none"], "margin": _words(MARGIN_TICKETS)},
	"best_thing_vote": {"choice": VOTE_CHOICE, "commander_spoke": BOOL, "map": MAP, "mode": ["conquest"], "result": ["win", "loss", "none"],
		"margin": _words(MARGIN_TICKETS)},
	"results_choice": {"choice": RESULTS_CHOICES, "share": BOOL, "replay": BOOL, "vote": VOTE_QUESTION, "voted": BOOL,
		"seconds": _words(RESULTS_SECONDS)},
	"perf": {"fps": _words(TelemetryService.FPS_BUCKETS), "load": _words(LOAD_SECONDS), "ping": _words(PING_MS) + ["offline"],
		"disconnects": Vector2i(0, 99), "device": DEVICES},
}
## Every event carries these, and nothing else about the player
static var COMMON: Dictionary = {"distinct_id": STAT_ID, "$process_person_profile": [false], "$geoip_disable": [true], "$lib": [TelemetryService.LIB]}

static var _id_word := RegEx.create_from_string("^(none|[a-z][a-z0-9_]{0,31})$")
static var _hex32 := RegEx.create_from_string("^[0-9a-f]{32}$")
static var _stamp := RegEx.create_from_string("^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\dZ$")

## What is wrong with one queued item ({event, properties, timestamp}); empty = it may be sent
static func problems(item: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var event := str(item.get("event", ""))
	if item.size() != 3 or not item.get("properties") is Dictionary or not _stamp.search(str(item.get("timestamp", ""))):
		out.append("%s: not {event, properties, timestamp}" % event)
		return out
	if not EVENTS.has(event):
		out.append("unknown event %s" % event)
		return out
	var spec: Dictionary = EVENTS[event]
	var props: Dictionary = item["properties"]
	for key: Variant in props:
		var rule: Variant = COMMON.get(key, spec.get(key, spec.get(str(key) + "?")))
		if rule == null:
			out.append("%s: unknown property %s" % [event, key])
		elif not allows(rule, props[key]):
			out.append("%s: %s=%s" % [event, key, str(props[key])])
	for key: String in COMMON.keys() + spec.keys():
		if not key.ends_with("?") and not props.has(key):
			out.append("%s: missing %s" % [event, key])
	return out

## True when `value` is what `rule` allows
static func allows(rule: Variant, value: Variant) -> bool:
	if rule is Array:
		return (value is String or value is bool) and (rule as Array).has(value)
	if rule is Vector2i:
		return value is int and value >= rule.x and value <= rule.y
	if rule is Dictionary:
		return value is Array and (value as Array).all(func(v: Variant) -> bool: return v is String and (rule["each"] as Array).has(v))
	match rule:
		BOOL:
			return value is bool
		MAP:
			return value is String and MapRegistry.get_def(StringName(value)) != null
		DATA_ID:
			return value is String and _id_word.search(value) != null
		STAT_ID:
			return value is String and _hex32.search(value) != null
		VOTE_CHOICE:
			return value is String and EndVote.option_ids("best_thing").has(value)
		VOTE_QUESTION:
			return value is String and (value == "none" or EndVote.question_ids().has(value))
	return false

## The word of the bucket `value` falls in (each row: [upper bound, word])
static func bucket(value: float, table: Array) -> String:
	for row: Array in table:
		if value < (row[0] as float):
			return row[1]
	return table.back()[1]

## A place as its 4 m grid cell: what a death sends in place of the coordinates
static func grid_cell(at: Vector3) -> Vector2i:
	return Vector2i(floori(at.x / GRID_M), floori(at.z / GRID_M))

## phone, tablet or desktop, from the platform, a touch screen and the screen class
static func device_class(platform: String, touch: bool, screen: String) -> String:
	if platform in ["android", "ios", "web_android", "web_ios"] or (touch and platform.begins_with("web")):
		return "phone" if screen == "small" else "tablet"
	return "desktop"

static func _words(table: Array) -> Array:
	return table.map(func(row: Array) -> String: return row[1])

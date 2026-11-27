class_name ShoutRules
extends RefCounted
# The shout (GAME_DESIGN 4, "one ritual, one button"): its rules with no nodes and no network, so the server, an
# offline match and the checks run the same code.
# A shout opens a call or answers one: a mate of the same crew within RANGE_M of where the call was opened, who
# shouts within WINDOW_S of the opening, answers it. The third voice of a call (the opener and two answers) makes it a
# chant, once. One shout per unit per GAP_S; more are dropped (the server's rate limit). Bots never open a call: each
# bot mate within range of a fresh call answers it with `bot_chance`, after BOT_DELAY_S. Those draws come from this
# object's own generator: the shout is cosmetic and never takes a number from the match's random numbers.

const RANGE_M: float = 15.0
const WINDOW_S: float = 3.0
const GAP_S: float = 3.0
const CHANT_VOICES: int = 3
## A bot mate answers a call this often ("bots answer sometimes": with 4 mates near, about one call in four is a chant)
const BOT_CHANCE: float = 0.3
## A bot answers this long after the opening (seconds): inside the window, never at once
const BOT_DELAY_S := Vector2(0.5, 2.5)

enum Kind { DROPPED, OPEN, ANSWER }

## Open calls: {id, team, opener (unit key), at (Vector3), t (seconds), voices (unit keys, the opener first), chanted}
var calls: Array = []
var bot_chance: float = BOT_CHANCE
## The match these rules belong to (the server keeps one set a match)
var match_id: int = -1
var dropped: int = 0
var chants: int = 0
var rng := RandomNumberGenerator.new()

var _last: Dictionary = {} # unit key -> the time of its last shout taken
var _next_id: int = 0
var _bots: Array = [] # [due (seconds), unit key, team], in the order they were rolled

func _init(seed_value: int = 20261123) -> void:
	rng.seed = seed_value

## A unit shouts. `key` names the unit (a seat, or an index in an offline match), `team` its crew, `at` where it
## stands, `now` the clock in seconds. `may_open` false: it only answers (a bot), and takes nothing when no call is
## open for it. Returns {kind (Kind), call (id), chant (true once a call has three voices), voices, at}.
func shout(key: int, team: int, at: Vector3, now: float, may_open: bool = true) -> Dictionary:
	_expire(now)
	if _last.has(key) and now - float(_last[key]) < GAP_S:
		dropped += 1
		return {"kind": Kind.DROPPED}
	for call: Dictionary in calls:
		if call.team == team and not (call.voices as Array).has(key) and now - float(call.t) <= WINDOW_S \
				and at.distance_to(call.at) <= RANGE_M:
			_last[key] = now
			call.voices.append(key)
			var chant: bool = not call.chanted and call.voices.size() >= CHANT_VOICES
			if chant:
				call.chanted = true
				chants += 1
			return {"kind": Kind.ANSWER, "call": call.id, "chant": chant, "voices": (call.voices as Array).duplicate(), "at": call.at}
	if not may_open:
		return {"kind": Kind.DROPPED}
	_last[key] = now
	_next_id += 1
	calls.append({"id": _next_id, "team": team, "opener": key, "at": at, "t": now, "voices": [key], "chanted": false})
	return {"kind": Kind.OPEN, "call": _next_id, "chant": false, "voices": [key], "at": at}

## A call was opened: each bot mate ([key, team, at] in `bots`) within range rolls whether it answers, and when.
## Every bot in range draws, in the order given: the same match makes the same answers.
func roll_bots(opened: Dictionary, team: int, bots: Array, now: float) -> void:
	if opened.get("kind", Kind.DROPPED) != Kind.OPEN:
		return
	for bot: Array in bots:
		if int(bot[1]) != team or (bot[2] as Vector3).distance_to(opened.at) > RANGE_M:
			continue
		var answers := rng.randf() < bot_chance
		var delay := rng.randf_range(BOT_DELAY_S.x, BOT_DELAY_S.y)
		if answers:
			_bots.append([now + delay, int(bot[0]), team])

## The bot answers due by `now`, taken off the list: [key, team] each (the caller shouts them with may_open false,
## from where each bot stands then)
func due_bots(now: float) -> Array:
	var due: Array = []
	var keep: Array = []
	for b: Array in _bots:
		if float(b[0]) <= now:
			due.append([b[1], b[2]])
		else:
			keep.append(b)
	_bots = keep
	return due

func pending_bots() -> int:
	return _bots.size()

func _expire(now: float) -> void:
	calls = calls.filter(func(c: Dictionary) -> bool: return now - float(c.t) <= WINDOW_S)
	for key in _last.keys():
		if now - float(_last[key]) >= GAP_S:
			_last.erase(key)

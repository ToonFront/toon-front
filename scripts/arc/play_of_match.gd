class_name PlayOfMatch
extends RefCounted
# The Play of the Match (GAME_DESIGN.md section 8.4): the best moment of the whole match, picked by the clip
# factory's highlight finder (ReplayHighlights), 6-8 s long, titled, tagged BOT when a bot made it. A person's
# moment wins over any bot's: when a human made a moment the finder keeps, the best of those is the pick (audit S8).
# On screen it has an in-world name: "Play of the Game" is Overwatch's term. MatchReplay plays it; any key skips it.

const SCREEN_NAME: String = "Talk of the Harbour"
const MIN_SECONDS: float = 6.0
const MAX_SECONDS: float = 8.0
const TAIL_SECONDS: float = 1.5 # after the decisive instant: the fall, the flag turning
const TITLES := {"headshot_streak": "Sharpshooter", "long_range": "Long shot", "low_hp_kill": "Last breath",
	"capture_under_fire": "Flag taken under fire", "last_stand": "Flag saved"}
## Every kind the finder knows (the sims count how often each one wins: check A10)
const KINDS: Array[String] = ["multi_kill", "headshot_streak", "long_range", "low_hp_kill", "capture_under_fire", "last_stand", "finish"]

## The best moment of `rec`: {kind, title, hero, hero_name, team, bot, from, to, key_time, caption, score}, or {}.
## `human_ids`: the recorder ids of the units people played (the rest are bots); the best human moment wins.
static func choose(rec: ReplayRecording, human_ids: Array = []) -> Dictionary:
	if rec == null or rec.duration() < 2.0:
		return {}
	var moments := ReplayHighlights.find(rec) # best first
	if moments.is_empty():
		return {}
	var human := moments.filter(func(x: Dictionary) -> bool: return human_ids.has(int(x["hero"])))
	var m: Dictionary = human[0] if not human.is_empty() else moments[0]
	var span := clip_span(m, rec.start_time(), rec.end_time())
	return {"kind": m["kind"], "title": title_of(m), "hero": int(m["hero"]), "hero_name": m["hero_name"], "team": m["team"],
		"bot": not human_ids.has(int(m["hero"])), "from": span.x, "to": span.y, "key_time": m["key_time"], "caption": m["caption"],
		"score": m["score"]}

static func title_of(m: Dictionary) -> String:
	match str(m["kind"]):
		"multi_kill":
			return String(ReplayHighlights.MULTI_NAMES.get(mini(int(m.get("count", 2)), 4), "Multi kill"))
		"finish":
			return "Comeback" if m.get("comeback", false) else "Down to the wire"
	return String(TITLES.get(m["kind"], "Moment"))

## The stretch to play: it ends TAIL_SECONDS after the decisive instant and lasts MIN..MAX seconds, starting at the
## moment's own start when that fits (all inside the recording)
static func clip_span(m: Dictionary, rec_start: float, rec_end: float) -> Vector2:
	var to := minf(rec_end, float(m["key_time"]) + TAIL_SECONDS)
	var from := clampf(float(m["start"]) - 0.5, to - MAX_SECONDS, to - MIN_SECONDS)
	return Vector2(maxf(from, rec_start), to)

## "Flag saved  -  Richter [BOT]"
static func label(potm: Dictionary) -> String:
	if potm.is_empty():
		return ""
	var who: String = "You" if potm["hero_name"] in ["Player", PlayerNames.own_name] and not potm["bot"] else Moderation.shown_name(str(potm["hero_name"])) # a muted name stays hidden (safety)
	return "%s  -  %s%s" % [potm["title"], who, "  [BOT]" if potm["bot"] else ""]

## Plays it over the paused match through the game-over screen's replay (false when it cannot)
static func play(replay: MatchReplay, potm: Dictionary) -> bool:
	if replay == null or replay.active or potm.is_empty() or replay.recorder == null:
		return false
	var clip := replay.recorder.recording.slice(potm["from"], potm["to"])
	replay.play(clip, {"id": potm["hero"], "name": potm["hero_name"], "reason": potm["kind"]},
		"%s  -  %s  -  any key to skip" % [SCREEN_NAME.to_upper(), label(potm)])
	return replay.active

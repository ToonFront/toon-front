class_name TelemetryService
extends Node
# Anonymous play statistics (the autoload "Telemetry"), so the owner can measure whether strangers come back and
# whether a match is fun (GAME_DESIGN.md 16). Off unless all three hold: the project names a host and a public
# project key (ProjectSettings HOST_SETTING and KEY_SETTING, both empty by default), and the player said yes
# (FeelSettings). Otherwise nothing is asked, stored, queued or sent. With them:
#   - the events and what each may carry: StatSchema. track() drops an event that breaks it (bools, whole numbers,
#     fixed words; places on a 4 m grid). session_start and perf come from here, settings_changed from FeelLayer,
#     the match's events from MatchStats (scripts/stats/match_stats.gd);
#   - the only id is the random one made at the yes (FeelSettings.anonymous_id), renewed once it is ID_MAX_DAYS old
#     (no long-lived id). Return rates come from the device's own counts (DeviceCounters), not from the id. Nothing
#     about the player: no name, no free text, no address (the server still sees each request's IP: turn on
#     "Discard client IP data");
#   - batched, and posted to <host>/batch/ in the PostHog capture format, by HTTPRequest. No cookie is set or read.
# Before a yes nothing is written for the statistics (no id, no counts, no arm); a no, or a later switch to no in the
# pause menu, drops the queue, the id and the device's counts at once.

## A yes: what the match held back while the question was open (its match_start, its first steps) may go now
signal statistics_on

const HOST_SETTING := "toon_front/telemetry/host"
const KEY_SETTING := "toon_front/telemetry/key"
const FLUSH_SECONDS: float = 30.0
const MAX_QUEUE: int = 20
const SESSION_DELAY_S: float = 30.0
## The longest one statistics id is sent: on the day it is this many days old a new one replaces it
const ID_MAX_DAYS: int = 7
const LIB := "toon-front"
## Frames per second, as the bucket a session reports (upper bounds)
const FPS_BUCKETS: Array = [[20.0, "under_20"], [30.0, "20_29"], [45.0, "30_44"], [58.0, "45_57"], [INF, "58_up"]]
## The only names settings_changed may carry
const SETTING_NAMES: Array[String] = ["sensitivity", "volume", "difficulty", "minimap", "statistics"]

## Posts one batch: (url: String, body: String) -> void. The game posts with an HTTPRequest; the checks put a
## recorder here, so no check ever reaches the network.
var sender: Callable = _post
## Seconds since the Unix epoch, UTC: the events' timestamps and the counters' days (the checks play a week on it)
var now_unix: Callable = Time.get_unix_time_from_system
## Batches handed to the sender since the game started
var sent_batches: int = 0
var queue: Array[Dictionary] = []
## Events StatSchema refused (never sent; the checks hold it at 0)
var dropped: int = 0
## The device's counts, read at the launch's first event after a yes (null until then)
var counters: DeviceCounters = null
## The match being followed (a MatchStats; untyped: an autoload that names the match's classes loads the whole
## match, models and all, while the engine starts, before the resource ids are known)
var stats: RefCounted = null
## Matches followed in this launch
var matches_bound: int = 0
## How the next match is joined (MatchStats sets it as a match ends: "play_again", "restart"; "" = first of launch)
var next_joined_via: String = ""
## Connections to a match server lost in this launch
var disconnects: int = 0
## Seconds from the engine's start to the first match on screen (-1: not yet)
var load_seconds: float = -1.0

var _clock: float = 0.0
var _frames: int = 0
var _session_sent: bool = false
var _perf_sent: bool = false
var _since_flush: float = 0.0
var _since_poll: float = 0.0
var _was_lost: bool = false
var _id_fresh: bool = false # the id was made by a yes in this launch (its day is today)

## True when the project names a host and a key: only then is the player asked
func configured() -> bool:
	return host() != "" and key() != ""

func host() -> String:
	return str(ProjectSettings.get_setting(HOST_SETTING, "")).strip_edges()

func key() -> String:
	return str(ProjectSettings.get_setting(KEY_SETTING, "")).strip_edges()

## True when the player should be asked (configured, not answered yet)
func should_ask() -> bool:
	return configured() and FeelSettings.statistics_consent == FeelSettings.CONSENT_UNASKED

## True when events are recorded and sent
func enabled() -> bool:
	return configured() and FeelSettings.statistics_consent == FeelSettings.CONSENT_YES and FeelSettings.anonymous_id != ""

## The player's answer, from the question panel or the pause menu
func answer(allowed: bool) -> void:
	var was := enabled()
	FeelSettings.set_statistics(allowed)
	if not allowed:
		queue.clear()
		counters = null
		DeviceCounters.erase(DeviceCounters.path_for(GameSettings.config_path))
	elif not was:
		_id_fresh = true
		if _clock >= SESSION_DELAY_S:
			_send_session_start() # a yes after the first 30 s still reports the session
		statistics_on.emit()

func track(event: String, properties: Dictionary = {}) -> void:
	if not enabled():
		return
	ensure_session()
	var props := properties.duplicate()
	props["distinct_id"] = FeelSettings.anonymous_id
	props["$process_person_profile"] = false # an anonymous event: no person profile is made from it
	props["$geoip_disable"] = true
	props["$lib"] = LIB
	var item := {"event": event, "properties": props, "timestamp": Time.get_datetime_string_from_unix_time(int(now_unix.call())) + "Z"}
	if not StatSchema.problems(item).is_empty():
		dropped += 1
		return
	queue.append(item)
	if queue.size() >= MAX_QUEUE:
		flush()

## Reads the device's counts at the launch's first event after a yes (DeviceCounters.begin_session), and renews the
## id once it is ID_MAX_DAYS old (an id whose day is not known, one from before this rule, is renewed at once)
func ensure_session() -> void:
	if counters == null:
		counters = DeviceCounters.new(DeviceCounters.path_for(GameSettings.config_path))
		counters.begin_session()
	var day := today()
	if counters.id_day < 0 and _id_fresh:
		counters.id_made(day)
	elif counters.id_day < 0 or day - counters.id_day >= ID_MAX_DAYS or day < counters.id_day:
		FeelSettings.anonymous_id = Crypto.new().generate_random_bytes(16).hex_encode()
		FeelSettings.save()
		counters.id_made(day)

## The device's arm of the commander test ("a": commander lines on, "b": off), "" while statistics are off. The
## radio-line code reads it: in arm "b" the commander stays silent (GAME_DESIGN.md 1.4, Test 1).
func arm() -> String:
	if not enabled():
		return ""
	ensure_session()
	return counters.arm

## match_start with the device's counts for this match (DeviceCounters.begin_match). False while statistics are
## off: the counts move only for a match that is reported.
func track_match_start(properties: Dictionary) -> bool:
	if not enabled():
		return false
	ensure_session()
	var props := properties.duplicate()
	props.merge(counters.begin_match(today()))
	track("match_start", props)
	return true

## The UTC day number of now_unix
func today() -> int:
	return floori(float(now_unix.call()) / 86400.0)

## Seconds since this launch started
func clock() -> float:
	return _clock

## What a new start of the game resets: the id, the counts read, the session and perf reports. The game starts
## fresh anyway; the checks call it to play a week of launches in one run.
func new_launch() -> void:
	counters = null
	next_joined_via = ""
	_id_fresh = false
	stats = null
	matches_bound = 0
	disconnects = 0
	load_seconds = -1.0
	_clock = 0.0
	_frames = 0
	_session_sent = false
	_perf_sent = false

## Hands the queued events to the sender as one batch
func flush() -> void:
	if not enabled():
		queue.clear()
		return
	if queue.is_empty():
		return
	var body := JSON.stringify({"api_key": key(), "batch": queue})
	queue = []
	_since_flush = 0.0
	sent_batches += 1
	sender.call(endpoint(), body)

func endpoint() -> String:
	return host().trim_suffix("/") + "/batch/"

## Follows a match (MatchStats): its events go out while the player said yes
func bind_match(game_manager: Node) -> void:
	stats = null
	if configured():
		matches_bound += 1
		stats = load("res://scripts/stats/match_stats.gd").new(self, game_manager)

## The commander's radio line was shown to the player (the radio-line code calls it once a line is on screen). The
## end-of-match vote offers "The Commander" only after one.
func note_commander_line() -> void:
	if stats:
		stats.set("commander_lines", int(stats.get("commander_lines")) + 1)

## The first match is on screen: the load time perf reports
func note_loaded() -> void:
	if load_seconds < 0.0:
		load_seconds = Time.get_ticks_msec() / 1000.0

## perf, once a launch (MatchStats sends it at the end of the launch's first match, or the window closing does)
func send_perf() -> void:
	if _perf_sent or not enabled():
		return
	_perf_sent = true
	var machine := session_properties()
	var client := get_node_or_null("/root/NetClient")
	var rtt: float = float(client.get("rtt_ms")) if client else -1.0
	track("perf", {"fps": machine["fps"], "load": StatSchema.bucket(maxf(load_seconds, 0.0), StatSchema.LOAD_SECONDS),
		"ping": "offline" if rtt < 0.0 else StatSchema.bucket(rtt, StatSchema.PING_MS), "disconnects": mini(disconnects, 99),
		"device": StatSchema.device_class(machine["platform"], machine["touch"], machine["screen"])})

## What a session reports about the machine (the checks read it)
func session_properties() -> Dictionary:
	var platform := OS.get_name().to_lower()
	for feature: String in ["web_android", "web_ios", "web_macos", "web_windows", "web_linuxbsd"]:
		if OS.has_feature(feature):
			platform = feature
	return {
		"renderer": renderer(),
		"platform": platform,
		"touch": DisplayServer.is_touchscreen_available(),
		"screen": screen_class(Vector2(DisplayServer.window_get_size())),
		"fps": fps_bucket(_frames / maxf(_clock, 0.001)),
	}

## The renderer in use: the project's choice where a RenderingDevice runs it, else the Compatibility (OpenGL / WebGL2)
## one; "dummy" when nothing is drawn
static func renderer() -> String:
	if DisplayServer.get_name() == "headless":
		return "dummy"
	if RenderingServer.get_rendering_device() == null:
		return "gl_compatibility"
	return str(ProjectSettings.get_setting("rendering/renderer/rendering_method"))

static func fps_bucket(fps: float) -> String:
	return StatSchema.bucket(fps, FPS_BUCKETS)

## small (a phone held sideways), medium (a tablet, a small laptop window) or large, by the window's short side
static func screen_class(window: Vector2) -> String:
	var short := minf(window.x, window.y)
	return "small" if short < 500.0 else "medium" if short < 900.0 else "large"

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the results screen pauses the match: its events still go out

func _process(delta: float) -> void:
	_clock += delta
	_frames += 1
	if not _session_sent and _clock >= SESSION_DELAY_S and enabled():
		_send_session_start()
	_since_flush += delta
	if _since_flush >= FLUSH_SECONDS:
		flush()
		_since_flush = 0.0
	_since_poll += delta
	if _since_poll >= 1.0:
		_since_poll = 0.0
		if configured():
			var client := get_node_or_null("/root/NetClient")
			var lost := client != null and bool(client.get("lost"))
			if lost and not _was_lost:
				disconnects += 1
			_was_lost = lost

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if stats:
			stats.call("closing")
		send_perf()
		flush()

func _send_session_start() -> void:
	_session_sent = true
	track("session_start", session_properties())

func _post(url: String, body: String) -> void:
	var request := HTTPRequest.new()
	request.timeout = 10.0
	add_child(request)
	request.request_completed.connect(func(_result: int, _code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void: request.queue_free())
	if request.request(url, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, body) != OK:
		request.queue_free()

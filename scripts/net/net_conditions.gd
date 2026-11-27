class_name NetConditions
extends RefCounted
# What the network does to the packets going one way: delay, jitter, loss and duplication. NetTransport holds two
# (up = what this end sends, down = what it receives), so one process can play a 150 ms link on localhost.
# Jitter is uniform in +/- jitter_ms around the latency. With `ordered` false a packet may overtake an earlier
# one (what an unreliable WebRTC channel does); with it true a packet never leaves before the one in front (TCP).
# A seeded generator: the same spec and seed drop and delay the same packets.

var latency_ms: float = 0.0
var jitter_ms: float = 0.0
## Share of packets dropped, 0..1
var loss: float = 0.0
## Share of packets sent twice, 0..1
var duplicate: float = 0.0
var ordered: bool = false

## Packets in flight: [release_ms, peer, bytes, tag], kept sorted by release time (the tag rides along: NetTransport
## marks with it which channel a packet is for)
var _queue: Array = []
var _last_release: float = 0.0
var _rng := RandomNumberGenerator.new()

# What it did, for the checks
var pushed: int = 0
var dropped: int = 0
var duplicated: int = 0

func _init(rng_seed: int = 1) -> void:
	_rng.seed = rng_seed

## True when this direction changes nothing (a packet is released the moment it is pushed)
func is_clean() -> bool:
	return latency_ms <= 0.0 and jitter_ms <= 0.0 and loss <= 0.0 and duplicate <= 0.0

## The friendly form for play by hand: a round trip (split half each way), jitter in ms, loss and duplicates in
## percent, e.g. options {"lag": "150", "jitter": "20", "loss": "2"} (command line or the page's address).
## Returns the spec for configure(), or "" when none of the keys is there.
static func spec_from_options(opts: Dictionary) -> String:
	if not (opts.has("lag") or opts.has("jitter") or opts.has("loss") or opts.has("dup")):
		return ""
	return "lat=%s,jit=%s,loss=%s,dup=%s" % [float(opts.get("lag", 0.0)) / 2.0, float(opts.get("jitter", 0.0)),
		float(opts.get("loss", 0.0)) / 100.0, float(opts.get("dup", 0.0)) / 100.0]

## Sets the fields from "lat=75,jit=10,loss=0.02,dup=0,ordered=0"; unknown keys are ignored
func configure(spec: String) -> NetConditions:
	for part in spec.split(",", false):
		var kv := part.split("=", true, 1)
		if kv.size() != 2:
			continue
		var value := kv[1].to_float()
		match kv[0].strip_edges():
			"lat", "latency":
				latency_ms = maxf(0.0, value)
			"jit", "jitter":
				jitter_ms = maxf(0.0, value)
			"loss":
				loss = clampf(value, 0.0, 1.0)
			"dup", "duplicate":
				duplicate = clampf(value, 0.0, 1.0)
			"ordered":
				ordered = value != 0.0
	return self

## A packet enters the link at `now_ms`
func push(now_ms: float, peer: int, bytes: PackedByteArray, tag: int = 0) -> void:
	pushed += 1
	if loss > 0.0 and _rng.randf() < loss:
		dropped += 1
		return
	_enqueue(now_ms, peer, bytes, tag)
	if duplicate > 0.0 and _rng.randf() < duplicate:
		duplicated += 1
		_enqueue(now_ms, peer, bytes, tag)

## The packets whose time has come, oldest release first: [[peer, bytes, tag], ...]
func pop_ready(now_ms: float) -> Array:
	var out: Array = []
	while not _queue.is_empty() and _queue[0][0] <= now_ms:
		var item: Array = _queue.pop_front()
		out.append([item[1], item[2], item[3]])
	return out

func in_flight() -> int:
	return _queue.size()

func _enqueue(now_ms: float, peer: int, bytes: PackedByteArray, tag: int) -> void:
	var release := now_ms + latency_ms + (_rng.randf_range(-jitter_ms, jitter_ms) if jitter_ms > 0.0 else 0.0)
	release = maxf(release, now_ms)
	if ordered:
		release = maxf(release, _last_release)
	_last_release = maxf(_last_release, release)
	# insert in release order (the queue is short: a few dozen packets at most)
	var i := _queue.size()
	while i > 0 and _queue[i - 1][0] > release:
		i -= 1
	_queue.insert(i, [release, peer, bytes, tag])

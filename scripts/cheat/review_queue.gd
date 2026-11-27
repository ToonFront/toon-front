class_name ReviewQueue
extends Node
# net_cheat rule 7, and the flags rules 6 and 10 read (GAME_DESIGN 13.2, the M7 row; feature rooms5).
#   7 statistics rank a review queue and never ban: per player and match, shots, hits and headshots, and the decoys
#     (rule 6) a player was shown and turned to. ranked() orders every row by how far its accuracy and headshot share
#     stand above everyone's (a robust z-score of rates shrunk toward the pool, so a short lucky streak does not lead)
#     plus TURN_WEIGHT a decoy turn. A person reviews the top of the queue; nothing in this folder removes a player.
#  10 a flag (flag(seat, why)) starts the match's full recording; when the match closes, a match with a flag keeps
#     its recording for review (ReviewStore, with the flagged players and why), one with no flag keeps none.
# Hook: NetServer.bind_match calls attach() (scripts/net/net_server.gd).

const NODE_NAME := "ReviewQueue"
const RECORDER_NAME := "ReviewRecorder" # not "ReplayRecorder": NetServer._lean must never take it for the killcam's
const MIN_SHOTS: int = 20 ## fewer shots than this in a row: no score from its rates (too little to judge)
const MAD_SCALE: float = 1.4826 ## a median absolute deviation times this estimates one standard deviation
const MIN_SPREAD: float = 0.05 ## the z-score's divisor never falls below this (every row alike would divide by 0)
const TURN_WEIGHT: float = 2.0

var server: Node = null
var review_dir: String = "user://review"
## seat -> why, for this match
var flags: Dictionary = {}
## "seat:owner" -> row, this match: {seat, name, human, shots, hits, heads, decoys, turned, match_id}
var rows: Dictionary = {}
## the rows of the matches closed so far (the newest MAX_CLOSED: a match server runs for days)
var closed: Array = []
## feature leaks: about 200 matches of 10 seats; the ranking reads these, the kept recordings stay on disk
const MAX_CLOSED: int = 2000
var recorder: ReplayRecorder = null

var _flagged: Array = [] # {seat, name, why, rec_id}
var _wired: Dictionary = {} # instance id -> true (a unit's enemy_hit, a weapon's shot_fired)
var _gm: GameManager = null

static func attach(srv: Node) -> ReviewQueue:
	var review := of(srv)
	if review == null:
		review = ReviewQueue.new()
		review.name = NODE_NAME
		review.server = srv
		review.review_dir = str(srv.options.get("review_dir", "user://review"))
		srv.add_child(review)
	review._bind()
	return review

static func of(srv: Node) -> ReviewQueue:
	if srv == null:
		return null
	return srv.get_node_or_null(NODE_NAME) as ReviewQueue

## A match was bound: close the last one if it was left open, then count this one's shots and hits
func _bind() -> void:
	var gm: GameManager = server._gm
	if gm != _gm:
		if _gm != null:
			close_match()
		_wired.clear() # feature leaks: the old match's units and weapons are gone; their ids only piled up
		_gm = gm
		if gm and not gm.match_ended.is_connected(_on_match_ended):
			gm.match_ended.connect(_on_match_ended, CONNECT_DEFERRED) # after the recorder wrote the match's end
	for unit: BaseCharacter in server.seats:
		if not is_instance_valid(unit):
			continue
		if not _wired.has(unit.get_instance_id()):
			_wired[unit.get_instance_id()] = true
			unit.enemy_hit.connect(_on_hit.bind(unit))
		for weapon in unit.weapons:
			if not _wired.has(weapon.get_instance_id()):
				_wired[weapon.get_instance_id()] = true
				weapon.shot_fired.connect(_on_shot.bind(unit))

## Marks a seat for review: rule 6 shows it decoys, and the match's recording is kept (rule 10). Never removes it.
func flag(seat: int, why: String) -> void:
	if seat < 0 or seat >= server.seats.size():
		return
	var unit: BaseCharacter = server.seats[seat]
	var c: Object = server._client_of(seat)
	if not flags.has(seat):
		_flagged.append({"seat": seat, "name": str(c.get("player_name")) if c else unit.character_name, "why": why, "rec_id": -1})
	flags[seat] = why
	if (recorder == null or not is_instance_valid(recorder)) and _gm != null:
		recorder = ReplayRecorder.attach(_gm, RECORDER_NAME) # a path: the whole match, not the killcam's ring
		recorder.save_path = "" # ReviewStore saves it, at the match's close
		recorder.name = RECORDER_NAME

## Ends this match's review: its rows join the closed ones; a flagged match's recording is kept. Returns the kept
## recording's path ("" when nothing was flagged).
func close_match() -> String:
	var path := ""
	if not flags.is_empty() and recorder != null and is_instance_valid(recorder):
		for f: Dictionary in _flagged:
			f.rec_id = recorder.id_of(server.seats[int(f.seat)]) if int(f.seat) < server.seats.size() else -1
		path = ReviewStore.keep(review_dir, recorder, {"match_id": int(server.match_id), "seats": _flagged.duplicate(true)})
	if recorder != null and is_instance_valid(recorder):
		recorder.queue_free()
	recorder = null
	closed.append_array(rows.values())
	if closed.size() > MAX_CLOSED:
		closed = closed.slice(closed.size() - MAX_CLOSED)
	rows.clear()
	flags.clear()
	_flagged.clear()
	return path

## Every row (closed and open), highest score first, each a copy with "score", "acc" and "head" added
func ranked() -> Array:
	var all: Array = []
	for r: Dictionary in closed + rows.values():
		all.append(r.duplicate())
	var shots := 0
	var hits := 0
	var heads := 0
	for r: Dictionary in all:
		shots += int(r.shots)
		hits += int(r.hits)
		heads += int(r.heads)
	var pool_acc := float(hits) / shots if shots > 0 else 0.0
	var pool_head := float(heads) / hits if hits > 0 else 0.0
	var accs: Array = []
	var head_shares: Array = []
	for r: Dictionary in all:
		r["acc"] = (float(r.hits) + MIN_SHOTS * pool_acc) / (float(r.shots) + MIN_SHOTS)
		r["head"] = (float(r.heads) + MIN_SHOTS * pool_head) / (float(r.hits) + MIN_SHOTS)
		if int(r.shots) >= MIN_SHOTS:
			accs.append(r.acc)
			head_shares.append(r.head)
	var acc_mid := _median(accs)
	var head_mid := _median(head_shares)
	var acc_spread := maxf(MAD_SCALE * _median(accs.map(func(x: float) -> float: return absf(x - acc_mid))), MIN_SPREAD)
	var head_spread := maxf(MAD_SCALE * _median(head_shares.map(func(x: float) -> float: return absf(x - head_mid))), MIN_SPREAD)
	for r: Dictionary in all:
		var score := TURN_WEIGHT * int(r.turned)
		if int(r.shots) >= MIN_SHOTS:
			score += maxf(0.0, (float(r.acc) - acc_mid) / acc_spread) + maxf(0.0, (float(r.head) - head_mid) / head_spread)
		r["score"] = score
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.score) > float(b.score))
	return all

## Rule 6 reports a decoy shown and a decoy turned to
func on_decoy(seat: int) -> void:
	var r := _row_of(seat)
	if not r.is_empty():
		r.decoys = int(r.decoys) + 1

func on_turn(seat: int) -> void:
	var r := _row_of(seat)
	if not r.is_empty():
		r.turned = int(r.turned) + 1

# ---- the counts ---------------------------------------------------------------------------------

func _on_shot(_is_blazing: bool, unit: BaseCharacter) -> void:
	var r := _row_of(server.seats.find(unit))
	if not r.is_empty():
		r.shots = int(r.shots) + 1

func _on_hit(is_headshot: bool, unit: BaseCharacter) -> void:
	var r := _row_of(server.seats.find(unit))
	if not r.is_empty():
		r.hits = int(r.hits) + 1
		r.heads = int(r.heads) + (1 if is_headshot else 0)

func _on_match_ended(_winner_is_blue: bool) -> void:
	close_match()

## The row of whoever plays `seat` now (a human and the bot that held the seat before are two rows)
func _row_of(seat: int) -> Dictionary:
	if seat < 0 or seat >= server.seats.size():
		return {}
	var c: Object = server._client_of(seat)
	var key := "%d:%s" % [seat, str(c.get("peer")) if c else "bot"]
	if not rows.has(key):
		var unit: BaseCharacter = server.seats[seat]
		rows[key] = {"seat": seat, "name": str(c.get("player_name")) if c else unit.character_name, "human": c != null,
			"shots": 0, "hits": 0, "heads": 0, "decoys": 0, "turned": 0, "match_id": int(server.match_id)}
	return rows[key]

static func _median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var v := values.duplicate()
	v.sort()
	var n := v.size()
	return float(v[n / 2]) if n % 2 == 1 else (float(v[n / 2 - 1]) + float(v[n / 2])) / 2.0

class_name ReviewStore
extends RefCounted
# net_cheat rule 10's shelf (GAME_DESIGN 13.2; M7, feature rooms5): a flagged match's recording is kept for review, then
# deleted on schedule. One recording is two files in the review folder: <unix>_<match>.tfrp (a ReplayRecording) and
# <that path>.json {saved_unix, keep_until_unix, match_id, seats: [{seat, name, why, rec_id}]}. The review tool is
# replay(): it plays a kept recording to its end with the replay player (scripts/replay/).

## Two weekly batches of review: a recording outlives the batch after the one it was flagged in
const KEEP_DAYS: int = 14
const DAY_S: int = 86400
const EXT := ".tfrp"
const REPLAY_STEP_S: float = 0.1
const PARKED_BELOW: float = -100.0 # a puppet the player parked (ReplayPlayer.PARKED) has not walked there

## Saves the recorder's recording and its card; returns the recording's path ("" when it could not be written)
static func keep(dir: String, rec: ReplayRecorder, meta: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(dir)
	var now := int(Time.get_unix_time_from_system())
	var path := dir.path_join("%d_%d%s" % [now, int(meta.get("match_id", 0)), EXT])
	var n := 1
	while FileAccess.file_exists(path):
		n += 1
		path = dir.path_join("%d_%d_%d%s" % [now, int(meta.get("match_id", 0)), n, EXT])
	if rec.save(path) != OK:
		return ""
	var card := meta.duplicate(true)
	card["saved_unix"] = now
	card["keep_until_unix"] = now + KEEP_DAYS * DAY_S
	var f := FileAccess.open(path + ".json", FileAccess.WRITE)
	if f == null:
		DirAccess.remove_absolute(path)
		return ""
	f.store_string(JSON.stringify(card))
	f.close()
	return path

## Every kept recording: [{path, meta}], oldest first
static func listed(dir: String) -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for file in DirAccess.get_files_at(dir):
		if not file.ends_with(EXT + ".json"):
			continue
		var card = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(file)))
		if card is Dictionary:
			out.append({"path": dir.path_join(file.trim_suffix(".json")), "meta": card})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.meta.get("saved_unix", 0)) < float(b.meta.get("saved_unix", 0)))
	return out

## Deletes every recording whose keep time has passed at `now_unix`; returns how many
static func sweep(dir: String, now_unix: float) -> int:
	var gone := 0
	for kept: Dictionary in listed(dir):
		if float(kept.meta.get("keep_until_unix", 0)) <= now_unix:
			DirAccess.remove_absolute(kept.path)
			DirAccess.remove_absolute(kept.path + ".json")
			gone += 1
	return gone

## The review tool: plays a kept recording under `parent` to its end. {ok, end, duration, moved: {rec_id: metres}}
static func replay(path: String, parent: Node) -> Dictionary:
	var rec := ReplayRecording.load_file(path)
	if rec == null:
		return {"ok": false}
	var player := ReplayPlayer.new()
	player.drive_flags = false
	parent.add_child(player)
	player.play(rec, rec.start_time(), rec.end_time())
	var moved: Dictionary = {}
	var at: Dictionary = {}
	var steps := 0
	var max_steps := ceili(rec.duration() / REPLAY_STEP_S) + 10
	while player.playing and steps < max_steps:
		player.advance(REPLAY_STEP_S)
		steps += 1
		for id: int in player.puppets:
			var p: Vector3 = (player.puppets[id] as Node3D).global_position
			if p.y > PARKED_BELOW and at.has(id) and (at[id] as Vector3).y > PARKED_BELOW:
				moved[id] = float(moved.get(id, 0.0)) + p.distance_to(at[id])
			at[id] = p
	var out := {"ok": true, "end": not player.playing and player.time >= player.end_time, "duration": rec.duration(), "moved": moved}
	player.stop()
	player.queue_free()
	return out

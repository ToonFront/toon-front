class_name CullView
extends RefCounted
# The client's side of net_cheat rule 5 (GAME_DESIGN 13.2; feature rooms5): a unit the server left out of the snapshot
# is hidden, not drawn at its last pose (net_client.gd _draw_others). Two writers share a unit's `visible`: that rule
# and the replays (the killcam, the finish replay), which hide every live unit while they run and give back what they
# found when they end. So while a replay runs, a unit the snapshot brings back stays hidden, and when the replay ends,
# each other unit is drawn again exactly when the snapshot has placed it.

const REPLAYS: Array[String] = ["Killcam", "MatchReplay"]

## True while a replay hides the live match
static func live_hidden(scene: Node) -> bool:
	if scene == null or not is_instance_valid(scene):
		return false
	for replay_name: String in REPLAYS:
		var r := scene.get_node_or_null(replay_name)
		if r != null and r.get("active") == true:
			return true
	return false

## Once a match scene is up: when a replay gives the view back, the snapshot decides again who is drawn
static func watch(scene: Node, client: Node) -> void:
	for replay_name: String in REPLAYS:
		var r := scene.get_node_or_null(replay_name)
		if r != null and r.has_signal("ended"):
			r.connect("ended", func(_skipped: bool) -> void: resync(client))

static func resync(client: Node) -> void:
	if not is_instance_valid(client):
		return
	var units: Dictionary = client.get("units")
	for id: int in units:
		if id != int(client.get("seat")) and is_instance_valid(units[id]):
			(units[id] as Node3D).visible = client.call("is_placed", id)

## The stats row's part: units the snapshot leaves out now (hidden), and how many of them are on the own team (0)
static func row(client: Node) -> Dictionary:
	var units: Dictionary = client.get("units")
	var seat := int(client.get("seat"))
	var own: BaseCharacter = units.get(seat) as BaseCharacter if units.has(seat) and is_instance_valid(units[seat]) else null
	var culled := 0
	var teammates := 0
	for id: int in units:
		if id == seat or not is_instance_valid(units[id]) or client.call("is_placed", id):
			continue
		culled += 1
		if own != null and int((units[id] as BaseCharacter).team) == int(own.team):
			teammates += 1
	return {"units_culled": culled, "culled_teammates": teammates}

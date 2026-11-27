class_name KillmarkReplay
extends CanvasLayer
# The kill confirm in "Watch the finish" and the Play of the Match (scripts/replay/match_replay.gd; lane killmark): the
# camera follows one unit, so the kill confirm shows for that unit's kills only, as it would on that player's screen.
# A layer of its own under the replay node, so it goes when the replay does; it runs while the match is paused.

var hero_id: int = -1
var marker := KillMarker.new()

static func attach(replay: ReplayPlayer, hero: int) -> KillmarkReplay:
	var layer := KillmarkReplay.new()
	layer.name = "KillmarkReplay"
	layer.hero_id = hero
	replay.add_child(layer)
	replay.event_fired.connect(layer._on_event)
	return layer

func _init() -> void:
	layer = 5
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(marker)

func _on_event(e: Array) -> void:
	if int(e[1]) == ReplayRecording.Kind.KILL and hero_id >= 0 and int(e[3]) == hero_id and int(e[2]) != hero_id:
		marker.flash(bool(e[4]))

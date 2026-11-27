extends Node
# Stand-ins for tests/suites/leak_fixes.gd (feature leaks): a match server as ReviewQueue reads it, and a NetClient as
# CartView reads it. Only the members those two read.

var _gm: GameManager = null
var seats: Array = []
var match_id: int = 0
var options: Dictionary = {}

class FakeClient extends RefCounted:
	var player: BaseCharacter = null
	var _own_pending: Array = []
	var _predicted: Dictionary = {}
	var _snaps: Array = []
	var stats: Dictionary = {"corrections": 0}
	var rtt_ms: float = 40.0
	var reports: int = 0
	func _report(_row: Dictionary) -> void:
		reports += 1

static func client_of(p: BaseCharacter) -> FakeClient:
	var c := FakeClient.new()
	c.player = p
	return c

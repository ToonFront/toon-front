extends Node
# A planted leak for tests/suites/leak_soak.gd: proves the soak's gate can see a leak (feature leaks, 2026-11-25).
# It lives under the root, outside the scene, so it survives every scene change like an autoload would.
#   kind 1: an Array that gains one int `rate` times a sim second (only the container grows; the counters do not)
#   kind 2: an Array that gains one RefCounted `rate` times a sim second (OBJECT_COUNT climbs `rate` a second too)
# rate 60 is one append each physics frame. The soak's default is kind 1 at rate 1: a container's growth as a % of
# its size does not depend on the rate, and 60 ints a second add ~0.4 MB of static memory a match, which the static
# bar would then have to carry.

var kind := 1
var rate := 1.0
var junk: Array = []
var _due := 0.0

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # the results screen pauses the tree; a leak does not stop for it

func _physics_process(delta: float) -> void:
	_due += rate * delta
	while _due >= 1.0:
		_due -= 1.0
		junk.append(RefCounted.new() if kind == 2 else junk.size())

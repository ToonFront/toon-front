extends "res://tests/suites/unstick_walks.gd"
# T-9's proof (2026-12-03): unstick_walks with one planted fault, the Cove sandbags bot held at the 1.6 m wall.
# Its "walks out within 8 s" check must FAIL here and PASS in unstick_walks. Not in any suites.d list (it is red by
# design); run it by name from a throwaway tree that lists it.

func planted() -> bool:
	return true

extends SceneTree
# Prints "LIBM <fingerprint>" (tests/ci/libm.gd) and quits.

func _init() -> void:
	print("LIBM ", preload("res://tests/ci/libm.gd").fingerprint())
	quit()

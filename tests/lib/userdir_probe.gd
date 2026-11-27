extends SceneTree
# Started by tests/suites/harness_userdir.gd through net_case.spawn: prints the user:// folder a child game process
# of the suites gets, then quits. Reads and writes nothing.

func _initialize() -> void:
	print("USERDIR ", OS.get_user_data_dir())
	quit()

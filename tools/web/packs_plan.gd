extends SceneTree
# The web build's pack plan (feature webload): which pack each file goes in, for tools/web/packs_split.mjs.
#
#   godot --headless --path <project> --script res://tools/web/packs_plan.gd -- out=<plan.json>
#
# Applies tools/web/packs.json to the project's dependency graph (scripts/front/pack_plan.gd) and writes the plan.
# Prints each pack's file count and source bytes, and the path patterns that name every file they can match.
# Exit 0 = written; 1 = the rules name something that is not there (a root, a glob, an expand rule).

func _init() -> void:
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("out="):
			out = arg.substr(4)
	var plan: RefCounted = load("res://scripts/front/pack_plan.gd").make()
	for p in plan.problems:
		printerr("packs_plan: ", p)
	var count := {}
	for f in plan.pack_of:
		count[plan.pack_of[f]] = int(count.get(plan.pack_of[f], 0)) + 1
	for pack in count:
		print("  %-18s %5d files  %7.2f MB source" % [pack, count[pack], plan.source_bytes(pack) / 1e6])
	for glob in plan.wide_patterns:
		print("  wide pattern (no expand rule): ", glob)
	if out != "":
		var fa := FileAccess.open(out, FileAccess.WRITE)
		fa.store_string(plan.to_json())
		fa.close()
		print("packs_plan: wrote ", out)
	quit(1 if not plan.problems.is_empty() else 0)

extends SceneTree
# The clip list for tools/voices/render.py: every clip the commander bank needs, from the game's own code
# (VoiceAudio.all_clips), as JSON. Run by render.py; by hand:
#   godot --headless --path . --script res://tools/voices/manifest.gd -- out=.runs/voices_manifest.json

func _initialize() -> void:
	var out := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="):
			out = a.substr(4)
	var lines := CommanderBank.starter_lines()
	var clips := VoiceAudio.all_clips(lines)
	var json := JSON.stringify({"lines": lines.size(), "speakers": VoiceAudio.current().speakers, "clips": clips}, " ")
	if out == "":
		print(json)
	else:
		var f := FileAccess.open(out, FileAccess.WRITE)
		f.store_string(json)
		f.close()
		print("%d clips from %d lines -> %s" % [clips.size(), lines.size(), out])
	quit(0 if not clips.is_empty() else 1)

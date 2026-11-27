extends "res://tests/lib/test_case.gd"
# The names a player or visitor reads (GAME_DESIGN 17 and M0.5). No borrowed or retired name in the game's text, the
# web page, the link preview or PLAY.md: "Seaside Skirmish" is a Battlefield Heroes map and "Battlefield Heroes" a live
# EA mark; "Peashooter" echoes Plants vs. Zombies; "Crimsons" and "Bluejackets" are the old team labels (now
# Smugglers and Marines, as in ART_STYLE). Also: the title is "Toon Front", the user:// folder stayed where the old
# title put it (saved settings survive the rename), and ART_STYLE names the team-coloured outline the code draws.
#
# It reads the source tree: TOON_FRONT_ROOT (tests/run_all.sh exports it), or res:// when run by hand.
# A code file counts with its string literals only (GDScript, Python), or with all but its comments (TypeScript and
# JSX, where text sits outside quotes). Ids, class names, file names and node paths are not text a player reads and
# keep the old words (peashooter_smg.tres, PeashooterSMG). scenes/dev/ is skipped: no player reaches it, and a dev
# unit's character_name seeds its look.

const TITLE := "Toon Front"
const SMG_NAME := "Musketoon"
const BLUE_NAME := "Marines"
const RED_NAME := "Smugglers"
## The folder the old title "Toon Front: Seaside Skirmish" made under app_userdata (":" becomes "-")
const LEGACY_USER_DIR := "Toon Front- Seaside Skirmish"

## [pattern, what it is]
const BANNED := [
	["(?i)seaside\\s+skirmish", "Seaside Skirmish (a Battlefield Heroes map)"],
	["(?i)\\bbattlefield\\s+heroes\\b", "Battlefield Heroes (a live EA mark)"],
	["(?i)\\bpeashooter\\b", "Peashooter (Plants vs. Zombies)"],
	["(?i)\\bcrimsons?\\b", "Crimson (the old red label)"],
	["(?i)\\bbluejackets?\\b", "Bluejacket (the old blue label)"],
]
const PLAIN_FILES := ["PLAY.md", "index.html", "metadata.json", "export_presets.cfg", "project.godot"]
const SKIP_DIRS := [".git", ".godot", "addons", "build", "build_web", "dist", "node_modules", ".venv", "venv", "__pycache__"]

var src_root := ""

func _path(rel: String) -> String:
	return src_root.path_join(rel)

func _text(rel: String) -> String:
	var f := FileAccess.open(_path(rel), FileAccess.READ)
	return f.get_as_text() if f else ""

## Files under rel with one of the extensions, as paths relative to the root
func _files(rel: String, exts: Array) -> Array[String]:
	var out: Array[String] = []
	var d := DirAccess.open(_path(rel))
	if d == null:
		return out
	for dir in d.get_directories():
		if not SKIP_DIRS.has(dir) and rel.path_join(dir) != "scenes/dev":
			out.append_array(_files(rel.path_join(dir), exts))
	for file in d.get_files():
		if exts.has(file.get_extension()):
			out.append(rel.path_join(file))
	return out

## The text of a GDScript or Python file a player can read: its string literals, without comments or NodePaths
func _strings_of_code(src: String) -> String:
	var rx := RegEx.create_from_string("#[^\\n]*|\"\"\"[\\s\\S]*?\"\"\"|'''[\\s\\S]*?'''|\"(?:[^\"\\\\\\n]|\\\\.)*\"|'(?:[^'\\\\\\n]|\\\\.)*'")
	var out := PackedStringArray()
	for m in rx.search_all(src):
		var s := m.get_string()
		if s.begins_with("#") or (m.get_start() > 0 and src[m.get_start() - 1] == "^"):
			continue
		out.append(s)
	return "\n".join(out)

## TypeScript and JSX without comments (JSX text sits outside quotes, so everything else counts)
func _without_ts_comments(src: String) -> String:
	var rx := RegEx.create_from_string("//[^\\n]*|/\\*[\\s\\S]*?\\*/|\"(?:[^\"\\\\\\n]|\\\\.)*\"|'(?:[^'\\\\\\n]|\\\\.)*'|`(?:[^`\\\\]|\\\\.)*`")
	var out := ""
	var at := 0
	for m in rx.search_all(src):
		if m.get_string().begins_with("//") or m.get_string().begins_with("/*"):
			out += src.substr(at, m.get_start() - at) + " "
			at = m.get_end()
	return out + src.substr(at)

## A scene or data file's quoted values, without its [section] headers (node names, paths and ids live there)
func _strings_of_resource(src: String) -> String:
	var headers := RegEx.create_from_string("(?m)^\\[[^\\n]*\\]\\s*$")
	var body := headers.sub(src, "", true)
	var out := PackedStringArray()
	for m in RegEx.create_from_string("\"(?:[^\"\\\\]|\\\\.)*\"").search_all(body):
		out.append(m.get_string())
	return "\n".join(out)

## Every file a player or visitor reads, as {relative path: the text of it that counts}
func _readable() -> Dictionary:
	var out := {}
	for rel in PLAIN_FILES:
		var text := _text(rel)
		if rel == "project.godot": # the legacy user folder is a folder name on disk, kept on purpose
			text = RegEx.create_from_string("(?m)^config/custom_user_dir_name=.*$").sub(text, "", true)
		out[rel] = text
	for rel in _files("scenes", ["tscn", "tres"]) + _files("data", ["tres"]):
		out[rel] = _strings_of_resource(_text(rel))
	for rel in _files("data", ["json"]):
		out[rel] = _text(rel)
	for rel in _files("scripts", ["gd"]) + _files("tools", ["gd", "py"]):
		out[rel] = _strings_of_code(_text(rel))
	for rel in _files("src", ["ts", "tsx"]):
		out[rel] = _without_ts_comments(_text(rel))
	return out

func run() -> void:
	src_root = OS.get_environment("TOON_FRONT_ROOT")
	if src_root == "":
		src_root = ProjectSettings.globalize_path("res://")
	var readable := _readable()
	metric("files_read", readable.size())
	check("the readable set covers the page shell, the preview tags, PLAY.md, scenes, data, scripts and tools",
		readable.size() >= 100 and not String(readable.get("PLAY.md", "")).is_empty() and not String(readable.get("export_presets.cfg", "")).is_empty()
		and readable.has("scripts/hud.gd") and readable.has("scenes/ui/hud.tscn") and readable.has("data/weapons/peashooter_smg.tres"),
		"%d files from %s" % [readable.size(), src_root])

	# ---------- no borrowed or retired name ----------
	for banned in BANNED:
		var rx := RegEx.create_from_string(banned[0])
		var hits: Array[String] = []
		for rel: String in readable:
			var text: String = readable[rel]
			for m in rx.search_all(text):
				var from := maxi(0, m.get_start() - 24)
				hits.append("%s: ...%s..." % [rel, text.substr(from, m.get_end() - from + 16).replace("\n", " ")])
		check("no \"%s\" in any text a player or visitor reads" % banned[1], hits.is_empty(), "%d hits: %s" % [hits.size(), str(hits.slice(0, 12))])

	# ---------- the title ----------
	var presets := ConfigFile.new()
	presets.load(_path("export_presets.cfg"))
	var head := String(presets.get_value("preset.0.options", "html/head_include", ""))
	var name_now := String(ProjectSettings.get_setting("application/config/name", ""))
	check("the title is \"%s\": project name (window, web page <title>, app manifest), og:title, twitter:title" % TITLE,
		name_now == TITLE and head.contains("og:title\" content=\"%s\"" % TITLE) and head.contains("twitter:title\" content=\"%s\"" % TITLE),
		"config/name \"%s\"; og:title %s; twitter:title %s" % [name_now,
			head.contains("og:title\" content=\"%s\"" % TITLE), head.contains("twitter:title\" content=\"%s\"" % TITLE)])
	# the old TypeScript prototype's page (index.html, metadata.json) stays in the private tree only; the public
	# export drops it (tools/release/export_public.sh), so its title is judged where the files are
	if FileAccess.file_exists(_path("index.html")) or FileAccess.file_exists(_path("metadata.json")):
		var page := _text("index.html")
		var meta = JSON.parse_string(_text("metadata.json"))
		check("the prototype page carries the title too: index.html <title>, metadata.json name",
			page.contains("<title>%s</title>" % TITLE) and meta is Dictionary and meta.get("name", "") == TITLE,
			"index.html title %s; metadata.json %s" % [page.contains("<title>%s</title>" % TITLE), meta.get("name", "") if meta is Dictionary else "unparsed"])

	# ---------- the names in use ----------
	var smg := load("res://data/weapons/peashooter_smg.tres") as WeaponStats
	var hud_names: Dictionary = (load("res://scripts/hud.gd") as GDScript).get_script_constant_map().get("TEAM_NAMES", {})
	var replay_names: Dictionary = (load("res://scripts/replay/replay_highlights.gd") as GDScript).get_script_constant_map().get("TEAM_NAMES", {})
	var clip_names: Dictionary = (load("res://tools/clips/clip_styles.gd") as GDScript).get_script_constant_map().get("TEAMS", {})
	var teams_ok := true
	for names: Dictionary in [hud_names, replay_names, clip_names]:
		teams_ok = teams_ok and names.size() == 2 and names.values()[0] == BLUE_NAME and names.values()[1] == RED_NAME
	check("the SMG is the %s; the teams are the %s (blue) and the %s (red) in the HUD, the replay captions and the clip hooks" % [SMG_NAME, BLUE_NAME, RED_NAME],
		smg != null and smg.display_name == SMG_NAME and teams_ok,
		"SMG \"%s\"; HUD %s; replay %s; clips %s" % [smg.display_name if smg else "?", hud_names.values(), replay_names.values(), clip_names.values()])

	# ---------- saved settings survive the rename ----------
	# user:// is <data>/godot/app_userdata/<config/name> unless a custom dir is set (Godot 4.3, OS_Unix and Windows);
	# the web build keeps its user:// in the IndexedDB mount /userfs, whatever the name
	var godot_dir := "godot" if OS.get_name() in ["Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD"] else "Godot"
	var legacy := OS.get_data_dir().path_join(godot_dir).path_join("app_userdata").path_join(LEGACY_USER_DIR)
	var user_dir := OS.get_user_data_dir()
	check("user:// is still the folder the old title made, so saved settings (user://settings.cfg) survive the rename",
		user_dir == legacy or (godot_dir == "Godot" and user_dir.to_lower() == legacy.to_lower()), "user:// = %s, legacy %s" % [user_dir, legacy])

	# ---------- ART_STYLE says what the code draws ----------
	var style := _text("ART_STYLE.md")
	var shader_text := _text("shaders/outline.gdshader")
	var visual_text := _text("scripts/character_visual.gd")
	check("ART_STYLE's look line says \"a team-coloured outline\" (shaders/outline.gdshader, set to the team colour in character_visual.gd), not a dark one",
		style.contains("a team-coloured outline") and not style.contains("dark outline") and shader_text.contains("uniform vec4 outline_color")
		and visual_text.contains("set_shader_parameter(\"outline_color\", _team_color)"),
		"team-coloured %s, dark %s" % [style.contains("a team-coloured outline"), style.contains("dark outline")])

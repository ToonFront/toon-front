extends RefCounted
# Which pack of the web build each file goes in (feature webload). tools/web/packs.json holds the rules; this applies
# them to the project's own dependency graph. tools/web/packs_plan.gd writes the result for tools/web/packs_split.mjs
# (tools/web_build.sh), and tests/suites/web_packs.gd checks it. Never used by the game itself.
#
#   boot       what the engine, the front door, the loading screen and the menus need: the boot roots, every map's
#              data (the door names the maps), every script with what it preloads (a script compiles together with
#              every class it names, so the door compiles most of the game's scripts), every shader; and all their
#              dependencies
#   map_<id>   what only that map uses: its scene and the files under it that nothing outside the map loads, that no
#              code or data names by path, and that boot does not hold
#   match      everything else: main.tscn, the characters, weapons, vehicles, shared props and sounds
#   <extra>    packs.json's extra_packs: the files their globs match, whatever else holds them (never boot: a boot file
#              that matches is a problem). A background pack (the commander voices) comes after the match starts.
#
# "Names by path": a "res://..." string in a script, or a string property in a scene or a resource (a skin's model
# path). A folder ("res://assets/vehicles/hero/") names every file under it; a pattern ("res://assets/props/%s/%s.glb")
# names what packs.json's "expand" makes of it, or every file it can match.

const RULES_PATH := "res://tools/web/packs.json"
const PRESETS_PATH := "res://export_presets.cfg"
const BOOT := "boot"
const MATCH := "match"
const MAP_PREFIX := "map_"
const CODE_EXTENSIONS: Array[String] = ["gd", "gdshader", "gdshaderinc"]

var rules: Dictionary = {}
## Every file the export ships, by its source path (an imported file by its source path: x.png, not x.png.import)
var files: PackedStringArray = []
## path -> the paths it loads with it (a scene's resources, a script's preloads)
var deps: Dictionary = {}
## path -> the paths that load it
var users: Dictionary = {}
## path -> its pack, for every file
var pack_of: Dictionary = {}
## map id -> the packs a match on it needs besides boot: [match, map_<id>, any extra pack that is not background]
var map_packs: Dictionary = {}
## The extra packs no match waits for
var background: PackedStringArray = []
## map id -> its scene
var map_scenes: Dictionary = {}
## The paths code and data name (see above), with everything they load: never in a map pack
var named: Dictionary = {}
## The boot pack's files
var boot: Dictionary = {}
## A rule that names nothing, a pattern packs.json does not expand
var problems: PackedStringArray = []
## Patterns that name every file they can match (no "expand" rule): listed in the build log
var wide_patterns: PackedStringArray = []

var _known: Dictionary = {}
var _excluded: PackedStringArray = []
var _resource_exts: Array = []

static func make(rules_path: String = RULES_PATH) -> RefCounted:
	var plan: RefCounted = load("res://scripts/front/pack_plan.gd").new()
	plan._build(rules_path)
	return plan

func _build(rules_path: String) -> void:
	var text := FileAccess.get_file_as_string(rules_path)
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		problems.append("%s: not a JSON object" % rules_path)
		return
	rules = parsed
	var presets := ConfigFile.new()
	if presets.load(PRESETS_PATH) == OK:
		for glob in str(presets.get_value("preset.0", "exclude_filter", "")).split(",", false):
			_excluded.append(glob.strip_edges())
	_scan("res://")
	for f in files:
		_known[f] = true
	for f in files:
		var list := _direct_deps(f)
		deps[f] = list
		for d in list:
			if not users.has(d):
				users[d] = []
			users[d].append(f)
	for id in MapRegistry.all_ids():
		map_scenes[String(id)] = MapRegistry.get_def(id).scene
	_name_paths()
	var roots: Array = []
	roots.append_array(rules.get("boot_roots", []))
	roots.append_array(MapRegistry.ROTATION + MapRegistry.QUICK)
	for f in files:
		if f.get_extension() in CODE_EXTENSIONS:
			roots.append(f)
	for glob in rules.get("boot_globs", []):
		var hits := _matching(str(glob))
		if hits.is_empty():
			problems.append("boot_globs: %s names no file" % glob)
		roots.append_array(hits)
	for root in rules.get("boot_roots", []) + rules.get("match_roots", []):
		if not _known.has(root):
			problems.append("%s is a root but no file the export ships" % root)
	boot = closure(roots)
	var exclusive := map_only()
	var extras: Dictionary = rules.get("extra_packs", {})
	for f in files:
		var extra := _extra_pack(f, extras)
		if extra != "" and boot.has(f):
			problems.append("%s matches the %s pack, but boot loads it (a preload?): it stays out of boot" % [f, extra])
		if extra != "":
			pack_of[f] = extra
		else:
			pack_of[f] = BOOT if boot.has(f) else (MAP_PREFIX + exclusive[f] if exclusive.has(f) else MATCH)
	for id in extras:
		if bool(extras[id].get("background", false)):
			background.append(id)
	for id in map_scenes:
		map_packs[id] = [MATCH, MAP_PREFIX + id]
		for e in extras:
			if not background.has(e):
				map_packs[id].append(e)

## Every path these load, with the roots themselves (only files the export ships)
func closure(roots: Array) -> Dictionary:
	var seen := {}
	var todo: Array = []
	for r in roots:
		if _known.has(r) and not seen.has(r):
			seen[r] = true
			todo.append(r)
	while not todo.is_empty():
		var f: String = todo.pop_back()
		for d in deps.get(f, []):
			if not seen.has(d):
				seen[d] = true
				todo.append(d)
	return seen

## path -> map id, for each file only one map uses: under that map's scene, loaded by nothing outside the map, named by
## no code or data. Boot is not taken out (the check that boot holds none of these reads it).
func map_only() -> Dictionary:
	var out := {}
	for id in map_scenes:
		var scene: String = map_scenes[id]
		var own := closure([scene])
		for f in own.keys():
			if f != scene and (named.has(f) or f.get_extension() in CODE_EXTENSIONS):
				own.erase(f)
		var changed := true
		while changed: # a file stays only while everything that loads it stays
			changed = false
			for f in own.keys():
				if f == scene:
					continue
				for u in users.get(f, []):
					if not own.has(u):
						own.erase(f)
						changed = true
						break
		for f in own:
			out[f] = id
	return out

## The plan for tools/web/packs_split.mjs: {boot, default, files: {path: pack}, maps: {id: [packs]}, probes}
func to_json() -> String:
	var probes := {MATCH: str(rules.get("match_roots", [""])[0])}
	for id in map_scenes:
		probes[MAP_PREFIX + id] = map_scenes[id]
	for id in rules.get("extra_packs", {}): # an extra pack's probe: its first file (none while no file matches)
		var own: Array = pack_of.keys().filter(func(f: String) -> bool: return pack_of[f] == id)
		own.sort()
		if not own.is_empty():
			probes[id] = own[0]
	return JSON.stringify({"boot": BOOT, "default": MATCH, "files": pack_of, "maps": map_packs, "probes": probes,
		"background": background}, " ", true)

## Bytes on disk of a pack's source files (a rough size before the export; the build measures the real packs)
func source_bytes(pack: String) -> int:
	var total := 0
	for f in pack_of:
		if pack_of[f] == pack:
			var real := ProjectSettings.globalize_path(f)
			for p in [real, real + ".import"]:
				if FileAccess.file_exists(p):
					var fa := FileAccess.open(p, FileAccess.READ)
					total += fa.get_length()
	return total

# ---- the graph -----------------------------------------------------------------------------------

func _scan(dir: String) -> void:
	var da := DirAccess.open(dir)
	if da == null or da.file_exists(".gdignore") and dir != "res://":
		return
	for sub in da.get_directories():
		if not sub.begins_with(".") and not _is_excluded(dir.path_join(sub) + "/"):
			_scan(dir.path_join(sub))
	if _resource_exts.is_empty():
		_resource_exts = Array(ResourceLoader.get_recognized_extensions_for_type("Resource"))
	for f in da.get_files():
		var path := dir.path_join(f)
		if f.ends_with(".import") or _is_excluded(path):
			continue
		var ext := f.get_extension()
		if da.file_exists(f + ".import") or ext in CODE_EXTENSIONS or ext in _resource_exts:
			files.append(path)

func _is_excluded(path: String) -> bool:
	var rel := path.trim_prefix("res://")
	for glob in _excluded:
		if rel.matchn(glob) or (rel.ends_with("/") and (rel + "x").matchn(glob)):
			return true
	return false

func _direct_deps(path: String) -> Array:
	var out: Array = []
	if path.get_extension() == "gd":
		var source := FileAccess.get_file_as_string(path)
		var re := RegEx.create_from_string("(?:preload\\(|^extends )\\s*\"(res://[^\"]+)\"")
		for m in re.search_all(source):
			out.append(m.get_string(1))
	elif not path.get_extension() in CODE_EXTENSIONS:
		for entry in ResourceLoader.get_dependencies(path):
			var at := String(entry).rfind("res://")
			if at >= 0:
				out.append(String(entry).substr(at).get_slice("::", 0))
	return out.filter(func(p: String) -> bool: return _known.has(p) and p != path)

# Every path code and data name, with all they load (see the head of this file)
func _name_paths() -> void:
	var ignore: Array = rules.get("literals_ignore", [])
	var expand: Dictionary = {}
	for rule in rules.get("expand", []):
		expand[str(rule.get("pattern", ""))] = rule
	var used_expand := {}
	var direct: Array = []
	var re := RegEx.create_from_string("\"(res://[^\"]*)\"")
	for f in files:
		var ext := f.get_extension()
		if not ext in ["gd", "tscn", "tres"] or ignore.any(func(r: Dictionary) -> bool: return f.matchn(str(r.get("glob", "")))):
			continue
		for line in FileAccess.get_file_as_string(f).split("\n"):
			if line.begins_with("[ext_resource") or line.begins_with("[gd_"):
				continue
			if ext == "gd":
				line = _code_part(line)
			for m in re.search_all(line):
				var lit := m.get_string(1)
				if lit == "res://":
					continue # "res://" alone: the start of a path built at run time (the suite checks those by name)
				if lit.contains("%"):
					if expand.has(lit):
						used_expand[lit] = true
						direct.append_array(_expanded(expand[lit]))
					else:
						var glob := lit.replace("%s", "*").replace("%d", "*")
						if not wide_patterns.has(glob):
							wide_patterns.append(glob)
						direct.append_array(_matching(glob))
				elif lit.ends_with("/"):
					if not wide_patterns.has(lit + "*"):
						wide_patterns.append(lit + "*")
					direct.append_array(_matching(lit + "*"))
				elif _known.has(lit):
					direct.append(lit)
	for pattern in expand:
		if not used_expand.has(pattern):
			problems.append("expand: no code names %s" % pattern)
	var scenes := map_scenes.values()
	named = closure(direct.filter(func(p: String) -> bool: return not p in scenes))

# A line of GDScript without its comment (a "#" outside a string)
static func _code_part(line: String) -> String:
	var quote := ""
	for i in line.length():
		var c := line[i]
		if quote != "":
			if c == quote and (i == 0 or line[i - 1] != "\\"):
				quote = ""
		elif c == "\"" or c == "'":
			quote = c
		elif c == "#":
			return line.substr(0, i)
	return line

func _expanded(rule: Dictionary) -> Array:
	var pattern := str(rule.get("pattern", ""))
	var where := str(rule.get("keys", "")).rsplit(":", true, 1)
	var script := load(where[0]) as Script if where.size() == 2 and ResourceLoader.exists(where[0]) else null
	var source: Variant = script.get_script_constant_map().get(where[1]) if script else null
	if not (source is Dictionary or source is Array):
		problems.append("expand %s: %s is no constant list" % [pattern, rule.get("keys", "")])
		return []
	var out: Array = []
	for key in (source.keys() if source is Dictionary else source):
		var parts: Array = []
		parts.resize(pattern.count("%s"))
		parts.fill(str(key))
		var path := pattern % parts
		if _known.has(path): # a key without a file is one the code leaves out (it checks that the file exists)
			out.append(path)
	return out

## The extra pack a file goes in ("" for none): the first whose glob matches it
static func _extra_pack(f: String, extras: Dictionary) -> String:
	for id in extras:
		for glob in extras[id].get("globs", []):
			if f.matchn(str(glob)):
				return str(id)
	return ""

func _matching(glob: String) -> Array:
	return Array(files).filter(func(f: String) -> bool: return f.matchn(glob))

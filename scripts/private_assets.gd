class_name PrivateAssets
# The asset files that live in the private asset repository (data/private_assets.txt): the Mixamo-derived characters
# and the acting clips. tools/fetch_assets.sh puts them in place. Without them the game plays with the robot fallback
# skin, and a test that needs them calls PrivateAssets.missing() and prints a SKIP line, never a silent pass or fail.

const LIST := "res://data/private_assets.txt"
const HOW := "tools/fetch_assets.sh puts them in place"

static var _told := false

## Every path on the list, as res:// paths
static func paths() -> PackedStringArray:
	var out := PackedStringArray()
	for line in FileAccess.get_file_as_string(LIST).split("\n"):
		line = line.strip_edges()
		if line != "" and not line.begins_with("#"):
			out.append("res://" + line.get_slice("  ", 1).strip_edges()) # "<sha256>  <path>"
	return out

## Whether the file at a res:// path is installed. The source file counts, not a stale import of it; an exported
## build holds only the imported resource.
static func installed(path: String) -> bool:
	return FileAccess.file_exists(path) or (OS.has_feature("template") and ResourceLoader.exists(path))

## The listed files that are not installed (all of them in a public clone before tools/fetch_assets.sh)
static func missing(only: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var out := PackedStringArray()
	for path in (only if not only.is_empty() else paths()):
		if not installed(path):
			out.append(path)
	return out

## The reason a test prints when it skips: how many files are missing, which, and how to get them
static func reason(only: PackedStringArray = PackedStringArray()) -> String:
	var gone := missing(only)
	return "private assets missing (%d): %s; %s" % [gone.size(), ", ".join(Array(gone).map(func(p): return String(p).trim_prefix("res://"))), HOW]

## One plain line, once a run, when the private files are missing: the game falls back, it does not fail
static func tell_once() -> void:
	if _told:
		return
	_told = true
	var gone := missing()
	if not gone.is_empty():
		print_rich("[assets] %d private asset files are missing (the Mixamo-rigged characters and the acting clips): every unit wears the robot fallback skin. %s." % [gone.size(), HOW])

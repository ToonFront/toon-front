extends "res://tests/lib/test_case.gd"
# The asset-provenance record (GAME_DESIGN 17, D14, D15): assets/PROVENANCE.csv has one row per asset file under
# assets/, and says where each came from. Importer output (*.import, and the textures Godot pulls out of a GLB, named
# <model>_<image>.<ext>) is not an asset and needs no row.
#
# Columns: path, nvdiffrast, source, kind, tool, licence, added, notes (path and nvdiffrast first, in that order).
#   nvdiffrast   yes / no: the mesh was made through a TRELLIS path, and both load NVIDIA's nvdiffrast, whose licence is
#                non-commercial (D14: keep such meshes out of paid items until lawyer question 25 is answered; they
#                are the list to re-bake once another baker is priced). A mesh of unknown source counts as yes until
#                its source is known. The list, mechanically:  grep -E '^[^,]+,yes,' assets/PROVENANCE.csv | cut -d, -f1
#   source       gemini | trellis | trellis2 | blender-script | mixamo | hand | other | unknown
#                trellis2 = a TRELLIS.2 mesh on record; trellis = a TRELLIS mesh whose model version (v1 or .2) is not
#                on record; other = made by a script outside Blender, or a third-party file (the licence says which);
#                unknown = no record, never a guess (the notes may say what is likely, marked UNVERIFIED)
#   added        the date and private repo commit that first brought the file in
#
# It reads the source tree: TOON_FRONT_ROOT (tests/run_all.sh exports it), or res:// when run by hand.

const RECORD := "assets/PROVENANCE.csv"
const COLUMNS := ["path", "nvdiffrast", "source", "kind", "tool", "licence", "added", "notes"]
const MESHES := ["glb", "gltf", "obj", "fbx"]
const SOURCES := ["gemini", "trellis", "trellis2", "blender-script", "mixamo", "hand", "other", "unknown"]

var src_root := ""

func _path(rel: String) -> String:
	return src_root.path_join(rel)

## The nvdiffrast value a row must carry: yes exactly for a TRELLIS mesh, and for a mesh of unknown source until it is
## known; never for anything else. Plan B is the one TRELLIS path without it: a trellis2 row whose tool names v2_bake.py
## is no, because the plan-B Modal image asserts nvdiffrast (and nvdiffrec_render) absent before and after it generates
## (tools/character_pipeline/modal_trellis.py, gen_v2), and its run log records it: build/weapons/modal_batch.log
## "LICENCE find_spec nvdiffrast=None". A trellis row (version not on record) stays yes whatever its tool says.
static func nvdiffrast_want(rel: String, source: String, tool: String) -> String:
	var plan_b := source == "trellis2" and tool.contains("v2_bake.py")
	return "yes" if (source in ["trellis", "trellis2"] and not plan_b) or (source == "unknown" and rel.get_extension() in MESHES) else "no"

## Every file under rel, relative to the root, hidden files and dot-folders left out
func _files(rel: String) -> Array[String]:
	var out: Array[String] = []
	var d := DirAccess.open(_path(rel))
	if d == null:
		return out
	for dir in d.get_directories():
		out.append_array(_files(rel.path_join(dir)))
	for file in d.get_files():
		out.append(rel.path_join(file))
	return out

## The textures Godot's importer writes beside a GLB (<model>_<image name>.<ext>, the image embedded in the GLB)
func _importer_output(glb_rel: String) -> Array[String]:
	var out: Array[String] = []
	var b := FileAccess.get_file_as_bytes(_path(glb_rel))
	if b.size() < 20:
		return out
	var json = JSON.parse_string(b.slice(20, 20 + b.decode_u32(12)).get_string_from_utf8())
	for img in (json.get("images", []) if json is Dictionary else []):
		if String(img.get("uri", "")) == "" and String(img.get("name", "")) != "":
			out.append(glb_rel.get_base_dir().path_join("%s_%s" % [glb_rel.get_file().get_basename(), img["name"]]))
	return out

func run() -> void:
	src_root = OS.get_environment("TOON_FRONT_ROOT")
	if src_root == "":
		src_root = ProjectSettings.globalize_path("res://")

	# the asset files: everything under assets/ but importer output and the record itself
	var all := _files("assets")
	var derived := {}
	for rel in all:
		if rel.get_extension() == "glb":
			for stem in _importer_output(rel):
				derived[stem] = true
	var assets: Array[String] = []
	for rel in all:
		if rel == RECORD or rel.get_extension() == "import" or derived.has(rel.get_basename()):
			continue
		assets.append(rel)
	metric("asset_files", assets.size())

	# the record
	var rows := {}
	var header := PackedStringArray()
	var duplicates: Array[String] = []
	var bad_width: Array[String] = []
	var f := FileAccess.open(_path(RECORD), FileAccess.READ)
	if f:
		header = f.get_csv_line()
		while not f.eof_reached():
			var line := f.get_csv_line()
			if line.size() == 1 and line[0].strip_edges() == "":
				continue
			if line.size() != header.size():
				bad_width.append("%s (%d fields)" % [line[0], line.size()])
				continue
			var row := {}
			for i in header.size():
				row[header[i]] = line[i].strip_edges()
			if rows.has(row["path"]):
				duplicates.append(row["path"])
			rows[row["path"]] = row
	var missing_columns := COLUMNS.filter(func(c): return not header.has(c))
	var comma_paths := rows.keys().filter(func(rel): return String(rel).contains(","))
	check("%s exists with the columns %s (path and nvdiffrast first, no comma in a path: the re-bake list is one grep), every row as wide as the header" % [RECORD, ", ".join(COLUMNS)],
		f != null and missing_columns.is_empty() and bad_width.is_empty() and header.size() >= 2 and header[0] == "path" and header[1] == "nvdiffrast" and comma_paths.is_empty(),
		"header %s; missing %s; bad rows %s; paths with a comma %s" % [header, missing_columns, bad_width, comma_paths])

	# Godot imports a .csv as a translation (one .translation file per column, shipped in the export): the committed
	# PROVENANCE.csv.import says skip
	var marker := FileAccess.get_file_as_string(_path(RECORD + ".import"))
	check("the record is neither imported nor exported (%s.import: importer=\"skip\"), so no .translation files appear" % RECORD,
		marker.contains("importer=\"skip\"") and not all.any(func(rel): return String(rel).get_file().begins_with("PROVENANCE.") and String(rel).ends_with(".translation")),
		"marker: %s" % marker.strip_edges().replace("\n", " "))

	var unrecorded := assets.filter(func(rel): return not rows.has(rel))
	check("every asset file under assets/ has a row in %s" % RECORD, unrecorded.is_empty() and assets.size() >= 100,
		"%d of %d files have a row; without one: %s" % [assets.size() - unrecorded.size(), assets.size(), str(unrecorded.slice(0, 15))])

	# a private asset file (data/private_assets.txt) keeps its row while tools/fetch_assets.sh has not put it in place
	var private_gone := PrivateAssets.missing()
	var stale := rows.keys().filter(func(rel): return not assets.has(rel) and not private_gone.has("res://" + rel))
	check("every row names an asset file that exists, once", stale.is_empty() and duplicates.is_empty(), "stale %s; duplicates %s" % [stale, duplicates])
	if not private_gone.is_empty():
		skip("the rows of the private asset files name files that exist", PrivateAssets.reason())

	var bad_source: Array[String] = []
	var no_tool: Array[String] = []
	var bad_nvd: Array[String] = []
	var rebake: Array[String] = []
	var counts := {}
	for rel: String in rows:
		var row: Dictionary = rows[rel]
		var source := String(row.get("source", ""))
		counts[source] = int(counts.get(source, 0)) + 1
		if not SOURCES.has(source):
			bad_source.append("%s: %s" % [rel, source])
		if source != "unknown" and String(row.get("tool", "")) == "":
			no_tool.append(rel)
		var nvd := String(row.get("nvdiffrast", ""))
		var want := nvdiffrast_want(rel, source, String(row.get("tool", "")))
		if nvd != want:
			bad_nvd.append("%s: %s / nvdiffrast %s, want %s" % [rel, source, nvd, want])
		if nvd == "yes":
			rebake.append(rel)
	for source in counts:
		metric("source_" + String(source).replace("-", "_"), counts[source])
	metric("nvdiffrast_meshes", rebake.size())
	check("every source is one of %s, and names its tool unless unknown" % " / ".join(SOURCES), bad_source.is_empty() and no_tool.is_empty() and not rows.is_empty(),
		"bad source %s; no tool %s" % [bad_source, no_tool])
	# the plan-B rule keeps its bite: made-up rows [source, tool, nvdiffrast, the check must flag it]
	var bite_bad := []
	for case: Array in [
			["trellis2", "tools/character_pipeline/build.sh: gen_mesh.py -> solidify.py", "no", true], # trellis2, not plan B
			["trellis2", "modal_trellis.py gen_v2 + v2_bake.py", "yes", true], # plan B marked yes
			["trellis", "modal_trellis.py gen_v2 + v2_bake.py", "no", true], # version not on record: stays yes
			["trellis2", "modal_trellis.py gen_v2 + v2_bake.py", "no", false]]: # plan B: no
		var flagged: bool = case[2] != nvdiffrast_want("assets/x/made_up.glb", case[0], case[1])
		if flagged != case[3]:
			bite_bad.append("%s / %s / %s: flagged %s" % [case[0], case[1], case[2], flagged])
	check("only plan B is a TRELLIS mesh without nvdiffrast: a trellis2 row marked no whose tool is not v2_bake.py fails, and so do plan B marked yes and a trellis row marked no",
		bite_bad.is_empty(), str(bite_bad))
	check("nvdiffrast is yes for every mesh made by a TRELLIS path (D14: non-commercial; the list to re-bake) and no for everything else",
		bad_nvd.is_empty() and not rows.is_empty() and rebake.all(func(rel): return String(rel).get_extension() in MESHES),
		"%d to re-bake; wrong: %s" % [rebake.size(), bad_nvd])

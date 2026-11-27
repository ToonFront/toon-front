extends "res://tests/lib/test_case.gd"
# Feature charm, step 6 part 1: the painted commander portraits on the radio card (GAME_DESIGN 1.2, 4: "his radio card is
# a painted portrait, bathtub included"). Design note 1 (2026-11-23): Gemini portraits, downscaled for the web.
#   1 a painted file per commander of CommanderCast.CAST at res://assets/commanders/<id>.png
#   2 the web budget: each file at most 384 px tall and 200 KB (the card is 84 px; 384 is plenty, design note)
#   3 the card shows the painted face for each commander (the Portrait's `face` is that file), not the silhouette
#   4 the face is cropped to a square inside the image and never upscaled on the card (source px >= drawn px)
#   5 the plain announcer keeps the radio grille (no face); an id with no file keeps the silhouette, without an error
# No match boot: the card is a plain Control. Found by duck typing (`face`, `face_region`), so the base FAILs.

const DIR := "res://assets/commanders/%s.png"
const MAX_TALL: int = 384
const MAX_BYTES: int = 200 * 1024

func run() -> void:
	timeout_sec = 120.0
	var ids: Array = CommanderCast.CAST.keys()
	var missing := ids.filter(func(id: String) -> bool: return not ResourceLoader.exists(DIR % id))
	check("a painted portrait per commander of CommanderCast.CAST (%s)" % DIR, not ids.is_empty() and missing.is_empty(), "missing %s" % str(missing))
	var over: Array = []
	for id: String in ids:
		if not ResourceLoader.exists(DIR % id):
			continue
		var tex := load(DIR % id) as Texture2D
		var bytes := FileAccess.get_file_as_bytes(DIR % id).size()
		if tex == null or tex.get_height() > MAX_TALL or bytes > MAX_BYTES:
			over.append("%s %s %d B" % [id, str(tex.get_size()) if tex else "?", bytes])
	check("each portrait fits the web budget (<= %d px tall, <= %d KB)" % [MAX_TALL, MAX_BYTES / 1024], missing.is_empty() and over.is_empty(), str(over))

	var shown: Array = []
	var bad_crop: Array = []
	for id: String in ids:
		var card := await _card({"id": "p_" + id, "team": int(CommanderCast.CAST[id].team), "commander": id, "intercepted": false,
			"announcer": false, "text": "Steady now.", "audio_s": 1.0})
		var portrait: Control = card.get("portrait")
		var face: Variant = portrait.get("face") if portrait else null
		if face is Texture2D and (face as Texture2D).resource_path == DIR % id:
			shown.append(id)
			var region: Variant = portrait.get("face_region")
			var drawn: float = portrait.size.x - 8.0
			var tex := face as Texture2D
			if not (region is Rect2) or not is_equal_approx(region.size.x, region.size.y) or not Rect2(Vector2.ZERO, tex.get_size()).encloses(region) \
					or region.size.x < drawn:
				bad_crop.append("%s %s drawn %.0f" % [id, str(region), drawn])
		card.queue_free()
	check("the radio card shows the painted face of each commander (Portrait.face is its file)", shown.size() == ids.size() and not ids.is_empty(), "shown %s of %s" % [str(shown), str(ids)])
	check("the face is a square crop inside the image and never upscaled on the card", shown.size() == ids.size() and bad_crop.is_empty(), str(bad_crop))

	var plain := await _card({"id": "p_plain", "team": 0, "commander": "", "intercepted": false, "announcer": true,
		"text": "The flag is taken.", "audio_s": 1.0})
	var plain_portrait: Control = plain.get("portrait")
	check("the plain announcer keeps the radio grille (no face)", plain_portrait != null and "face" in plain_portrait and plain_portrait.get("face") == null)
	plain_portrait.call("show_speaker", "nobody_has_this_face", 0)
	await frames(2)
	check("an id with no painted file keeps the silhouette (no face, no error)", "face" in plain_portrait and plain_portrait.get("face") == null)
	plain.queue_free()

func _card(entry: Dictionary) -> Control:
	var card: Control = load("res://scripts/commander_voice/radio_card.gd").new()
	root.add_child(card)
	await frames(2)
	card.call("enqueue", entry)
	await frames(3)
	return card

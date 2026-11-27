extends Node
# killmark_net's probe inside the real client (tests/suites/killmark_net.gd starts the client with probe=<this file>;
# NetClient adds it as a child, on the editor binary only). At each kill the server names the client's own unit the
# killer of (EV_KILL -> GameManager.unit_killed), it watches the HUD for 1.5 s and reports one "killmark" row: what
# the kill confirm showed (count, box share, how long fully visible, when gone), the word, the sound, the feed row.

var client: NetClient
var hud: HUD = null
var _watching: Array = [] # [{t0_ms, shown0, sounds0, full_s, gone_s, victim, headshot}]
var kills_by_me: int = 0

func _ready() -> void:
	client = get_parent() as NetClient

func _process(_delta: float) -> void:
	if hud == null:
		if client.gm == null or not is_instance_valid(client.gm) or client.player == null:
			return
		var scene := client.gm.get_parent()
		hud = scene.get_node_or_null("HUD") as HUD
		if hud == null:
			return
		client.gm.unit_killed.connect(_on_kill)
		client._report({"event": "killmark_ready", "seat": client.seat})
		return
	var km: Control = hud.kill_marker
	var now := Time.get_ticks_msec()
	for w: Dictionary in _watching.duplicate():
		var age := (now - int(w["t0_ms"])) / 1000.0
		if km.modulate.a >= 0.95 and w["gone_s"] < 0.0:
			w["full_s"] = age
		if km.modulate.a <= 0.02 and w["gone_s"] < 0.0:
			w["gone_s"] = age
		if age >= 1.5:
			_watching.erase(w)
			client._report(w.merged({"event": "killmark"}))

func _on_kill(victim: BaseCharacter, killer: BaseCharacter, headshot: bool) -> void:
	if killer == null or killer != client.player or victim == killer:
		return
	kills_by_me += 1
	# read in the same frame, after the HUD's own handler ran (it connected first)
	var km: Control = hud.kill_marker
	var h := km.get_viewport_rect().size.y
	var geometry := Callable(km, "geometry")
	var box_share := -1.0
	if km.has_method("geometry"):
		var pts := []
		var g: Dictionary = geometry.call(h)
		for tk: Array in g["ticks"]:
			pts.append(tk[1])
		var r := Rect2(pts[0], Vector2.ZERO)
		for p: Vector2 in pts:
			r = r.expand(p)
		box_share = (maxf(r.size.x, r.size.y) + 2.0) / h # the ticks are the outermost stroke; +1 px of outline each side
	var row := {}
	for e: Dictionary in hud.kill_feed.entries:
		if e["victim"] == victim.character_name and e["killer"] == killer.character_name:
			row = e
			break
	var snd: AudioStreamPlayer = km.get("sound")
	var w := {"t0_ms": Time.get_ticks_msec(), "victim": victim.character_name, "headshot": headshot, "kills_by_me": kills_by_me,
		"shown": int(km.get("shown")), "sounds_played": int(km.get("sounds_played")) if km.get("sounds_played") != null else -1,
		"sound_playing": snd != null and snd.playing, "showing": km.call("is_showing"), "box_share": box_share,
		"word": str(km.get("word")) if km.get("word") != null else "",
		"word_cap_share": float(km.call("word_cap", h)) / h if km.has_method("word_cap") else 0.0,
		"feed_row": not row.is_empty(), "feed_by_me": bool(row.get("by_me", false)),
		"full_s": 0.0, "gone_s": -1.0}
	_watching.append(w)

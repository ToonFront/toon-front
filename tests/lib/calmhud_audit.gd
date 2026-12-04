extends RefCounted
# What the desktop HUD puts on screen, read from the live tree (lane calmhud, pillar 8 "a calm, readable HUD").
# One element = one visible Control that draws something: a Label, RichTextLabel or Button with text, a bar, a picture,
# a panel with a filled box, a ColorRect or a custom drawer. Containers only lay out, so they are not elements.
# Each element has an "ink" test: which screen points it really covers (a Label covers its text box, the vignette only
# where its shader is strong, the crosshair only its ticks, the damage arc only its ring). The enemy-cover check uses it.

## A point counts as covered when the element's alpha there is at least this
const INK_ALPHA: float = 0.35
## Plain words of 3 letters or less that are words, not codes (A2: a player reads them without decoding)
const SHORT_WORDS: PackedStringArray = ["a", "an", "the", "of", "in", "on", "to", "up", "and", "at", "by", "for", "is",
	"it", "you", "your", "no", "out", "off", "go", "get", "got", "new", "now", "all", "one", "two", "won", "set",
	"run", "hit", "low", "top", "who", "are", "was", "has", "him", "her", "his", "its", "our", "us", "we", "me", "my",
	"be", "do", "so", "or", "not", "yet", "but", "per", "big", "way", "day", "end", "act", "aim", "map", "kit", "hat",
	"gun", "fly", "dug", "box", "net", "bar", "cap", "ink", "dry", "wet", "old", "fix", "use", "own", "see", "say",
	"try", "lit", "led", "ate", "bot", "foe"]

## Every visible drawing Control in `vp` (the root viewport): [{node, kind, rect, ink, alpha, text, path}]
static func elements(vp: Viewport) -> Array:
	var out: Array = []
	var screen := vp.get_visible_rect()
	for c: Control in vp.find_children("*", "Control", true, false):
		if c.get_viewport() != vp or not c.is_visible_in_tree() or not _layer_visible(c):
			continue
		var kind := kind_of(c)
		if kind == "":
			continue
		var alpha := alpha_of(c)
		if alpha < 0.05:
			continue
		var rect := c.get_global_rect()
		var ink := ink_rect(c, kind)
		if kind not in ["crosshair", "arc", "vignette", "toolmark"] and not ink.intersects(screen):
			continue
		out.append({"node": c, "kind": kind, "rect": rect, "ink": ink, "alpha": alpha, "text": text_of(c),
			"path": str(vp.get_path_to(c))})
	return merged(out)

## A number or a name drawn on its own bar (or ring) reads as one gauge: such a text joins that element
static func merged(els: Array) -> Array:
	var out: Array = []
	var gauges := els.filter(func(e: Dictionary) -> bool: return e.kind == "bar" or e.kind == "ring")
	for e: Dictionary in els:
		if e.kind == "text":
			var host: Variant = null
			for g: Dictionary in gauges:
				if (g.rect as Rect2).grow(3.0).encloses(e.ink as Rect2):
					host = g
					break
			if host != null:
				host.text = (str(host.text) + " " + str(e.text)).strip_edges()
				host["joined"] = str(host.get("joined", "")) + " " + str(e.path).get_file()
				continue
		out.append(e)
	return out

static func _layer_visible(c: Node) -> bool:
	var n := c.get_parent()
	while n:
		if n is CanvasLayer and not (n as CanvasLayer).visible:
			return false
		n = n.get_parent()
	return true

## What a Control draws, or "" for a pure layout node
static func kind_of(c: Control) -> String:
	if c is Crosshair:
		return "crosshair"
	if c is DamageArc:
		return "arc" if not (c as DamageArc).arcs().is_empty() else ""
	# drawers that sit over the whole screen and draw only on need: idle = not an element
	if c is SoundCues:
		return "drawn" if AccessSettings.show_sounds and not (c as SoundCues).cues.is_empty() else ""
	if c is ToolMark:
		return "toolmark" if (c as ToolMark).mark != &"" or not (c as ToolMark).drawn_rects().is_empty() else ""
	if c is KillFeed:
		return "drawn" if not (c as KillFeed).entries.is_empty() else ""
	if c is ColorRect and c.material is ShaderMaterial and (c.material as ShaderMaterial).shader \
			and str((c.material as ShaderMaterial).shader.resource_path).ends_with("vignette.gdshader"):
		return "vignette" if float((c.material as ShaderMaterial).get_shader_parameter("strength")) > 0.0 else ""
	if c is Label or c is RichTextLabel or c is Button:
		return "text" if text_of(c) != "" or (c is Button and (c as Button).icon != null) else ""
	if c.get_script() and (c.get_script() as Script).get_global_name() == &"ChargeRing": # by name: the base has none
		return "ring"
	if c is Range:
		return "bar"
	if c is TextureRect:
		return "picture" if (c as TextureRect).texture != null else ""
	if c is ColorRect:
		return "fill" if (c as ColorRect).color.a > 0.02 else ""
	if c is Panel or c is PanelContainer:
		var box := c.get_theme_stylebox(&"panel")
		if box is StyleBoxFlat and (box as StyleBoxFlat).bg_color.a > 0.02:
			return "panel"
		return "panel" if box is StyleBoxTexture else ""
	if c is Container:
		return ""
	var s: Script = c.get_script()
	if s and _script_draws(s):
		return "drawn"
	return ""

static func _script_draws(s: Script) -> bool:
	while s:
		if s.source_code.contains("func _draw("):
			return true
		s = s.get_base_script()
	return false

static func text_of(c: Control) -> String:
	if c is Label:
		return (c as Label).text.strip_edges()
	if c is RichTextLabel:
		return (c as RichTextLabel).get_parsed_text().strip_edges()
	if c is Button:
		return (c as Button).text.strip_edges()
	return ""

static func alpha_of(c: CanvasItem) -> float:
	var a := c.self_modulate.a
	var n: Node = c
	while n is CanvasItem:
		a *= (n as CanvasItem).modulate.a
		n = n.get_parent()
	if c is Panel or c is PanelContainer:
		var box := (c as Control).get_theme_stylebox(&"panel")
		if box is StyleBoxFlat:
			a *= (box as StyleBoxFlat).bg_color.a
	if c is ColorRect and not (c.material is ShaderMaterial):
		a *= (c as ColorRect).color.a
	return a

## The box a Control's ink fills: a Label's text, else its rect
static func ink_rect(c: Control, kind: String) -> Rect2:
	var r := c.get_global_rect()
	if kind == "text" and c is Label:
		var l := c as Label
		var font := l.get_theme_font(&"font")
		var px := l.get_theme_font_size(&"font_size")
		var sz := font.get_multiline_string_size(l.text, l.horizontal_alignment, -1, px)
		sz.x = minf(sz.x, r.size.x) if r.size.x > 0.0 else sz.x
		var x := r.position.x
		match l.horizontal_alignment:
			HORIZONTAL_ALIGNMENT_CENTER:
				x += (r.size.x - sz.x) * 0.5
			HORIZONTAL_ALIGNMENT_RIGHT:
				x += r.size.x - sz.x
		var y := r.position.y
		match l.vertical_alignment:
			VERTICAL_ALIGNMENT_CENTER:
				y += (r.size.y - sz.y) * 0.5
			VERTICAL_ALIGNMENT_BOTTOM:
				y += r.size.y - sz.y
		return Rect2(Vector2(x, y), sz)
	if c is KillFeed: # only the rows on screen cover, not the empty box under them (lane deadeye, main's ruling 12-03)
		return (c as KillFeed).drawn_rect()
	if kind == "toolmark":
		var tm := c as ToolMark
		if tm.mark == &"lens" or tm.mark == &"": # the lens mark says where it draws, also while it fades (lane playui, P19)
			return tm.drawn_rects()[0] if not tm.drawn_rects().is_empty() else Rect2()
		var cam := c.get_viewport().get_camera_3d()
		if cam == null or cam.is_position_behind(tm.at):
			return Rect2()
		return Rect2(cam.unproject_position(tm.at) - Vector2(32.0, 32.0), Vector2(64.0, 64.0))
	return r

## Does element `e` cover screen point `p`?
static func covers(e: Dictionary, p: Vector2, screen: Vector2) -> bool:
	match str(e.kind):
		"vignette":
			var c := e.node as ColorRect
			var uv := (p - c.get_global_rect().position) / c.get_global_rect().size
			var edge := smoothstep(0.35, 0.95, (uv - Vector2(0.5, 0.5)).length() * 1.35)
			return edge * float((c.material as ShaderMaterial).get_shader_parameter("strength")) * 0.75 >= INK_ALPHA
		"crosshair":
			var ch := e.node as Crosshair
			var d := p - ch.get_global_rect().position
			# main ruling (part 4, C-14): the crosshair's own centre dot over the aimed enemy is not clutter, so its box
			# does not count; the ticks and every other element still do
			if d.length() <= Crosshair.DOT_RADIUS + 1.0:
				return false
			var along := maxf(absf(d.x), absf(d.y))
			var across := minf(absf(d.x), absf(d.y))
			var side := Vector2(signf(d.x), 0.0) if absf(d.x) >= absf(d.y) else Vector2(0.0, signf(d.y))
			var start: float = ch.call("tick_start", side) if ch.has_method("tick_start") else ch.gap
			return across <= Crosshair.TICK_WIDTH * 0.5 + 1.0 and along >= start - 1.0 and along <= start + Crosshair.TICK_LENGTH + 1.0
		"arc":
			var arc := e.node as DamageArc
			var rect := arc.get_global_rect()
			var centre := rect.position + rect.size * 0.5
			var radius := minf(rect.size.x, rect.size.y) * DamageArc.RADIUS_SHARE
			var v := p - centre
			for a: Dictionary in arc.arcs():
				if float(a.alpha) < INK_ALPHA:
					continue
				var bearing := rad_to_deg(atan2(v.x, -v.y))
				if absf(v.length() - radius) <= float(a.width) * 0.5 + 1.5 \
						and absf(angle_difference(deg_to_rad(bearing), deg_to_rad(float(a.bearing_deg)))) <= deg_to_rad(DamageArc.HALF_SPAN_DEG):
					return true
			return false
	return float(e.alpha) >= INK_ALPHA and (e.ink as Rect2).has_point(p)

## How strongly `e` covers point `p` (0..1): its alpha there, as a viewer sees it (main ruling 13d). A crosshair tick
## over an enemy is drawn dimmed (Crosshair.tick_alpha); every other covering element counts as 1.
static func cover_weight(e: Dictionary, p: Vector2, screen: Vector2) -> float:
	if not covers(e, p, screen):
		return 0.0
	if str(e.kind) == "crosshair" and (e.node as Object).has_method("tick_alpha"):
		var d := p - (e.node as Control).get_global_rect().position
		var side := Vector2(signf(d.x), 0.0) if absf(d.x) >= absf(d.y) else Vector2(0.0, signf(d.y))
		return float((e.node as Object).call("tick_alpha", side))
	return 1.0

## The share (0..1) of `box` that any of `els` covers, sampled on an n x n grid and weighted by the covering alpha;
## also the element that covers most
static func cover_share(els: Array, box: Rect2, screen: Vector2, n: int = 12) -> Dictionary:
	var hit := 0.0
	var by: Dictionary = {}
	for iy in n:
		for ix in n:
			var p := box.position + Vector2((ix + 0.5) / n * box.size.x, (iy + 0.5) / n * box.size.y)
			var top := 0.0
			for e: Dictionary in els:
				var w := cover_weight(e, p, screen)
				if w > 0.0:
					by[e.path] = float(by.get(e.path, 0.0)) + w
					top = maxf(top, w)
			hit += top
	var worst := ""
	var most := 0.0
	for k: String in by:
		if float(by[k]) > most:
			most = by[k]
			worst = k
	return {"share": hit / float(n * n), "worst": worst, "worst_share": most / float(n * n)}

## Every letter-word of 3 letters or less in `text` that is neither a plain word nor a key name
static func codes_in(text: String, key_names: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var word := ""
	for i in text.length() + 1:
		var ch := text[i] if i < text.length() else " "
		var letter := (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z")
		if letter:
			word += ch
			continue
		if word != "" and word.length() <= 3 and not SHORT_WORDS.has(word.to_lower()) and not key_names.has(word):
			out.append(word)
		word = ""
	return out

## The names of the keys bound to every action, as the game prints them (AccessInput.label_of)
static func key_names() -> PackedStringArray:
	var out := PackedStringArray(["Tab", "Esc", "Alt", "Ctrl", "Shift", "Space", "Enter"])
	for action: StringName in InputMap.get_actions():
		for ev: InputEvent in InputMap.action_get_events(action):
			var t := AccessInput.label_of(ev)
			for part in t.split(" "):
				if part != "" and not out.has(part):
					out.append(part)
	return out

## The font family a text Control draws with
static func family_of(c: Control) -> String:
	var f: Font = c.get_theme_font(&"normal_font") if c is RichTextLabel else c.get_theme_font(&"font")
	return f.get_font_name() if f else "(none)"

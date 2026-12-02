extends RefCounted
# Every panel the player sees now, read from the live tree (lane playui): no name is listed here, so a new overlay is
# seen by the check on the day it is added.
#   an element = a visible Control that draws something, with its own rect on the canvas:
#     Label / RichTextLabel with text    the text's own box (a wide label with a short line counts as the short line)
#     Panel, PanelContainer, ProgressBar, TextureRect, ColorRect, Button, LineEdit
#     a Control drawn in code (a script _draw, or a `draw` connection): its rect, or what its (or its layer's)
#                                        `drawn_rects()` says; a wash of the whole screen (vignette, flash) is no panel
#   its `top` = the child of the CanvasLayer (or of the plain Node) it hangs under: one panel, one owner
# A full-canvas ColorRect / TextureRect is a backdrop (the vignette): not a panel. A full-canvas code drawer that does
# not say its drawn_rects() is returned as `undeclared`: the check fails on it, since nobody can see where it draws.

const SEEN_ALPHA := 0.08
const BACKDROP := 0.8 ## share of the canvas
const PLAIN: Array = ["Panel", "PanelContainer", "ProgressBar", "TextureProgressBar", "TextureRect", "ColorRect", "Button", "LineEdit", "NinePatchRect"]

static func alpha_of(c: CanvasItem) -> float:
	var a := c.self_modulate.a
	var n: Node = c
	while n is CanvasItem:
		a *= (n as CanvasItem).modulate.a
		n = n.get_parent()
	return a

static func top_of(c: Control) -> Node:
	var n: Node = c
	while n.get_parent() is CanvasItem:
		n = n.get_parent()
	return n

## A node (or one it hangs under) taken off the viewport's canvas by its visibility layer draws nothing
static func culled(c: CanvasItem) -> bool:
	var n: Node = c
	while n is CanvasItem:
		if (n as CanvasItem).visibility_layer & c.get_viewport().canvas_cull_mask == 0:
			return true
		n = n.get_parent()
	return false

## Who says where the control draws: itself, or the layer that draws through it (its parent, not a CanvasItem)
static func teller(c: Control) -> Node:
	if c.has_method("drawn_rects"):
		return c
	var up := c.get_parent()
	return up if up and not up is CanvasItem and up.has_method("drawn_rects") else null

static func draws_in_code(c: Control) -> bool:
	if c.has_method("drawn_rects"):
		return true
	if not c.get_signal_connection_list(&"draw").is_empty():
		return true
	var s: Script = c.get_script()
	while s:
		for m: Dictionary in s.get_script_method_list():
			if m.name == "_draw":
				return true
		s = s.get_base_script()
	return false

## The box the text fills, inside the label's own rect and alignment
static func text_rect(l: Label) -> Rect2:
	var font := l.get_theme_font(&"font")
	var px := l.get_theme_font_size(&"font_size")
	var r := l.get_global_rect()
	if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
		return r
	var w := 0.0
	for line in l.text.split("\n"):
		w = maxf(w, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)
	var s := l.get_global_transform().get_scale()
	var h := minf(r.size.y, l.get_line_count() * l.get_line_height() * s.y)
	w = w * s.x
	var x := r.position.x
	match l.horizontal_alignment:
		HORIZONTAL_ALIGNMENT_CENTER: x += (r.size.x - w) * 0.5
		HORIZONTAL_ALIGNMENT_RIGHT: x += r.size.x - w
	var y := r.position.y
	match l.vertical_alignment:
		VERTICAL_ALIGNMENT_CENTER: y += (r.size.y - h) * 0.5
		VERTICAL_ALIGNMENT_BOTTOM: y += r.size.y - h
	return Rect2(x, y, w, h)

## {"items": [{node, top, rect}], "undeclared": [node]}
static func visible_panels(root: Node, canvas: Vector2) -> Dictionary:
	var items: Array = []
	var undeclared: Array = []
	for node in root.find_children("*", "Control", true, false):
		var c := node as Control
		if not c.is_visible_in_tree() or alpha_of(c) < SEEN_ALPHA or c.get_viewport() != root.get_viewport():
			continue
		var rects: Array = []
		if c is Label:
			if (c as Label).text.strip_edges() != "":
				rects = [text_rect(c)]
		elif c is RichTextLabel:
			if (c as RichTextLabel).get_parsed_text() != "":
				rects = [c.get_global_rect()]
		elif PLAIN.has(c.get_class()):
			var r := c.get_global_rect()
			if r.size.x * r.size.y >= BACKDROP * canvas.x * canvas.y:
				continue
			if c is ColorRect and (c as ColorRect).color.a < SEEN_ALPHA:
				continue
			rects = [r]
		elif draws_in_code(c):
			var tells := teller(c)
			if tells:
				rects = tells.call("drawn_rects")
			else:
				var r := c.get_global_rect()
				if r.size.x * r.size.y >= BACKDROP * canvas.x * canvas.y:
					undeclared.append(c)
					continue
				rects = [r]
		if culled(c):
			continue # after the drawer had to say where it draws
		for r: Rect2 in rects:
			if r.size.x > 1.0 and r.size.y > 1.0:
				items.append({"node": c, "top": top_of(c), "rect": r})
	return {"items": items, "undeclared": undeclared}

static func _text_meets(a: Control, b: Control) -> bool:
	if a == b or a.is_ancestor_of(b) or b.is_ancestor_of(a):
		return false
	for pair: Array in [[a, b], [b, a]]: # a bar may carry its text (PLAIN): that is its design
		if pair[0] is Label and (pair[1] is Label or (not PLAIN.has(pair[1].get_class()) and draws_in_code(pair[1]))):
			return true
	return false

## Pairs of different tops whose rects meet by more than `slack` px both ways: [{a, b, cut}]; and those off screen
## Two texts, or a text and a code-drawn sign, never meet inside one panel either (a line over them can not be read).
static func conflicts(items: Array, canvas: Vector2, slack: float = 1.0) -> Dictionary:
	var hit: Array = []
	var off: Array = []
	var screen := Rect2(Vector2.ZERO, canvas).grow(slack)
	for i in items.size():
		if not screen.encloses(items[i].rect):
			off.append(items[i])
		for j in range(i + 1, items.size()):
			if items[i].top == items[j].top and not _text_meets(items[i].node, items[j].node):
				continue
			var cut: Rect2 = (items[i].rect as Rect2).intersection(items[j].rect)
			if cut.size.x > slack and cut.size.y > slack:
				hit.append({"a": items[i], "b": items[j], "cut": cut})
	return {"hit": hit, "off": off}

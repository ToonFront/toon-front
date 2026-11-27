extends "res://tests/lib/test_case.gd"
# The HUD's words never sit on each other (feature intfix4, 2026-11-23). A 1280 x 720 shot showed "CREW LV 1 / THEM LV 1"
# (scripts/perks/perk_bar.gd) on top of "[C] Squad: Auto" (scripts/command/squad_command.gd), bottom left.
# The check: in a running match, no two visible labels of the screen layers (HUD, FeelLayer, TouchControls, ...) share
# a pixel of their text boxes, at 1280 x 720 and 1920 x 1080, with the mouse and with the touch layer on.
# A text box is the part of a label its text fills (the label's minimum size placed by its alignment), not the whole
# label rect: a label laid out wide for long text (the squad line is 392 units wide) only draws where its words are.
# An autowrapped or clipped label has no such minimum: its whole rect counts.

const SCREENS: Array = [Vector2i(1280, 720), Vector2i(1920, 1080)]

## The part of the label its text fills, on the canvas
static func text_box(label: Label) -> Rect2:
	var rect := label.get_global_rect()
	if label.autowrap_mode != TextServer.AUTOWRAP_OFF or label.clip_text or label.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
		return rect
	var scale := label.get_global_transform().get_scale()
	var want := label.get_minimum_size() * scale
	var box := Rect2(rect.position, Vector2(minf(want.x, rect.size.x), minf(want.y, rect.size.y)))
	match label.horizontal_alignment:
		HORIZONTAL_ALIGNMENT_CENTER:
			box.position.x += (rect.size.x - box.size.x) * 0.5
		HORIZONTAL_ALIGNMENT_RIGHT:
			box.position.x += rect.size.x - box.size.x
	match label.vertical_alignment:
		VERTICAL_ALIGNMENT_CENTER:
			box.position.y += (rect.size.y - box.size.y) * 0.5
		VERTICAL_ALIGNMENT_BOTTOM:
			box.position.y += rect.size.y - box.size.y
	return box

## Seen on screen: visible in the tree, not faded out, with words
static func shown(label: Label) -> bool:
	if not label.is_visible_in_tree() or label.text.strip_edges() == "":
		return false
	var alpha := label.self_modulate.a
	var n: Node = label
	while n is CanvasItem:
		alpha *= (n as CanvasItem).modulate.a
		n = n.get_parent()
	return alpha > 0.05

## Every shown label of the match's screen layers, as [path, text box]
func screen_labels() -> Array:
	var out := []
	for layer in main_node.find_children("*", "CanvasLayer", true, false):
		if not (layer as CanvasLayer).visible:
			continue
		for node in layer.find_children("*", "Label", true, false):
			var label := node as Label
			if shown(label):
				out.append([str(main_node.get_path_to(label)), text_box(label), label.text.strip_edges().left(24)])
	return out

static func overlaps(labels: Array) -> Array:
	var out := []
	for i in labels.size():
		for j in range(i + 1, labels.size()):
			var a: Rect2 = labels[i][1]
			var b: Rect2 = labels[j][1]
			if a.intersects(b) and a.intersection(b).get_area() > 1.0:
				out.append("'%s' (%s) on '%s' (%s)" % [labels[i][2], labels[i][0].get_file(), labels[j][2], labels[j][0].get_file()])
	return out

func run() -> void:
	for touch_on: bool in [false, true]:
		for screen: Vector2i in SCREENS:
			root.size = screen
			await boot(4)
			var touch := main_node.get_node_or_null("TouchControls") as TouchControls
			if touch_on and touch:
				touch.call("_activate")
			await sim_seconds(2.0)
			var labels := screen_labels()
			var canvas := root.get_visible_rect().size
			var bad := overlaps(labels)
			var how := "touch" if touch_on else "desktop"
			for l: Array in labels: # the map of the screen's words, for whoever reads the log
				print("LABEL %s %dx%d %s '%s' %s" % [how, screen.x, screen.y, str(l[1]), l[2], l[0]])
			check("%s, %d x %d: no two shown HUD labels overlap (%d labels on a %d x %d canvas)" % [how, screen.x, screen.y, labels.size(), canvas.x, canvas.y],
				bad.is_empty() and labels.size() >= 4 and (not touch_on or (touch != null and touch.active)), "; ".join(bad))
			await unboot()
	root.size = Vector2i(1280, 720)

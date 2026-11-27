class_name CrewBadge
extends RefCounted
# The crew badge (feature party, rubric D5): the mark a human wears beside its name on the scoreboard and in the kill
# feed. A bot never wears one: it keeps its BOT tag (BotTag). The badge is a small drawn shield with one of 8 plain
# charges, chosen from the name, so a player finds their own at a glance. It holds no letters and no free text (two
# initials can spell things), and it adds no colour: the caller passes the name's own colour.

const CHARGES: int = 8 # chevron, bar, pale, roundel, cross, bend, two bars, chief
const WIDTH: float = 0.82 # of the height
const INK := Color(0.04, 0.07, 0.13) # the score sheet's panel colour: the charge is cut out of the shield

## What the badge of `shown_name` looks like: {charge: 0-7, flip: bool}; {} for no name (no badge)
static func style(shown_name: String) -> Dictionary:
	if shown_name == "":
		return {}
	var h := shown_name.hash()
	return {"charge": h % CHARGES, "flip": (h >> 3) & 1 == 1}

## The width a badge of height `px` takes in a row, with the gap to the name after it
static func advance(px: float) -> float:
	return px * WIDTH + 5.0

## Draws the badge on `canvas` (inside its _draw) with its top left corner at `at`
static func draw(canvas: CanvasItem, at: Vector2, px: float, shown_name: String, colour: Color) -> void:
	var look := style(shown_name)
	if look.is_empty():
		return
	var w := px * WIDTH
	var ink := Color(INK, colour.a)
	var flip: bool = look.flip
	var shield := PackedVector2Array([at, at + Vector2(w, 0.0), at + Vector2(w, px * 0.55), at + Vector2(w * 0.5, px), at + Vector2(0.0, px * 0.55)])
	canvas.draw_colored_polygon(shield, colour)
	var mid := at + Vector2(w * 0.5, px * 0.42)
	var line := maxf(px * 0.16, 1.5)
	match int(look.charge):
		0: # chevron (point up, or down when flipped)
			var tip := px * (-0.2 if not flip else 0.2)
			canvas.draw_polyline(PackedVector2Array([mid + Vector2(-w * 0.32, -tip), mid + Vector2(0.0, tip), mid + Vector2(w * 0.32, -tip)]), ink, line)
		1: # bar
			canvas.draw_line(mid + Vector2(-w * 0.5, 0.0), mid + Vector2(w * 0.5, 0.0), ink, line * (1.6 if flip else 1.0))
		2: # pale
			canvas.draw_line(Vector2(mid.x, at.y), Vector2(mid.x, at.y + px), ink, line * (1.6 if flip else 1.0))
		3: # roundel (a ring when flipped)
			if flip:
				canvas.draw_arc(mid, px * 0.2, 0.0, TAU, 16, ink, line * 0.8)
			else:
				canvas.draw_circle(mid, px * 0.2, ink)
		4: # cross (a saltire when flipped)
			var a := Vector2(w * 0.3, 0.0) if not flip else Vector2(w * 0.26, px * 0.24)
			var b := Vector2(0.0, px * 0.3) if not flip else Vector2(-w * 0.26, px * 0.24)
			canvas.draw_line(mid - a, mid + a, ink, line)
			canvas.draw_line(mid - b, mid + b, ink, line)
		5: # bend
			var d := Vector2(w * 0.4, px * 0.34) * Vector2(-1.0 if flip else 1.0, 1.0)
			canvas.draw_line(mid - d, mid + d, ink, line)
		6: # two bars
			for dy: float in [-0.14, 0.14]:
				canvas.draw_line(mid + Vector2(-w * 0.5, px * dy), mid + Vector2(w * 0.5, px * dy), ink, line * 0.8)
		_: # chief (a base when flipped)
			var y := at.y + (px * 0.14 if not flip else px * 0.6)
			var half := w * 0.5 if not flip else w * 0.36
			canvas.draw_line(Vector2(mid.x - half, y), Vector2(mid.x + half, y), ink, line * 1.5)

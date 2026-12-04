class_name AbilityIcons
extends RefCounted
# Lane kitfeel: one drawn icon for each ability, painted ON its gauge (the F, E and Q cells), so it costs no texture
# and no extra HUD element. While the ability cools, the seconds left stand in its place.
# SHAPES: polylines in a 24 x 24 box (a closed shape repeats its first point); a circle is [centre, Vector2(radius, 0)]
# under "o".

const BOX: float = 24.0
const INK := Color(1.0, 0.97, 0.9)
const EDGE := Color(0.05, 0.06, 0.08, 0.9)
const DIM := Color(0.72, 0.74, 0.78)
const SHAPES := {
	&"grapnel": {"l": [[12, 2, 12, 19], [5, 13, 6, 18, 12, 21, 18, 18, 19, 13], [3, 16, 5, 13, 8, 15], [16, 15, 19, 13, 21, 16]], "o": []},
	&"shoulder_barge": {"l": [[3, 12, 15, 12], [11, 6, 17, 12, 11, 18], [21, 4, 21, 20]], "o": []},
	&"boarding_party": {"l": [[6, 22, 6, 2, 20, 6, 6, 11]], "o": [[15, 17, 3]]},
	&"stew_pot": {"l": [[4, 10, 6, 20, 18, 20, 20, 10, 4, 10], [9, 6, 9, 3], [15, 6, 15, 3]], "o": []},
	&"field_bandage": {"l": [[9, 3, 15, 3, 15, 9, 21, 9, 21, 15, 15, 15, 15, 21, 9, 21, 9, 15, 3, 15, 3, 9, 9, 9, 9, 3]], "o": []},
	&"pepper_pot": {"l": [[8, 9, 16, 9, 18, 21, 6, 21, 8, 9], [9, 6, 15, 6]], "o": [[4, 4, 1], [20, 4, 1], [12, 2, 1]]},
	&"sandbags": {"l": [[2, 14, 11, 14, 11, 20, 2, 20, 2, 14], [13, 14, 22, 14, 22, 20, 13, 20, 13, 14], [7, 6, 17, 6, 17, 12, 7, 12, 7, 6]], "o": []},
	&"keg_mine": {"l": [[7, 6, 17, 6, 20, 14, 17, 22, 7, 22, 4, 14, 7, 6], [5, 11, 19, 11], [5, 17, 19, 17], [12, 6, 15, 1]], "o": []},
	&"blazing_barrel": {"l": [[12, 2, 17, 9, 14, 8, 12, 12, 9, 8, 7, 10, 12, 2]], "o": [[12, 17, 5]]},
	&"spyglass": {"l": [[3, 15, 10, 8], [7, 19, 14, 12], [3, 15, 7, 19], [10, 6, 18, 14]], "o": [[18, 6, 4]]},
	&"slip_away": {"l": [[5, 19, 9, 13, 20, 4, 11, 15, 5, 19], [6, 10, 14, 18]], "o": [[18, 18, 2], [21, 13, 1]]}, # lane deadeye: the Stealth (the knife out of the smoke)
	&"signal_bell": {"l": [[4, 18, 7, 14, 8, 7, 12, 4, 16, 7, 17, 14, 20, 18, 4, 18]], "o": [[12, 21, 2]]},
	&"flare": {"l": [[12, 22, 12, 13], [12, 2, 12, 5], [5, 5, 7, 7], [19, 5, 17, 7], [3, 11, 6, 11], [21, 11, 18, 11]], "o": [[12, 10, 3]]},
}

static func has(id: StringName) -> bool:
	return SHAPES.has(id)

## Paints the icon of `id` in `rect` on `on`, or the whole seconds left while it cools
static func paint(on: CanvasItem, id: StringName, rect: Rect2, cooling: float, lit: bool, font: Font) -> void:
	if cooling > 0.0:
		var text := str(ceili(cooling))
		var px := roundi(rect.size.y * 0.72)
		var at := Vector2(rect.position.x, rect.position.y + rect.size.y * 0.5 + (font.get_ascent(px) - font.get_descent(px)) * 0.5)
		on.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, px, 5, EDGE)
		on.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, px, INK)
		return
	if not SHAPES.has(id):
		return
	var k := rect.size.y / BOX
	for ink: bool in [false, true]:
		var colour := (INK if lit else DIM) if ink else EDGE
		var width := (2.4 if ink else 5.0) * k
		for flat: Array in SHAPES[id]["l"]:
			var pts := PackedVector2Array()
			for i in range(0, flat.size(), 2):
				pts.append(rect.position + Vector2(flat[i], flat[i + 1]) * k)
			on.draw_polyline(pts, colour, width, true)
		for c: Array in SHAPES[id]["o"]:
			on.draw_arc(rect.position + Vector2(c[0], c[1]) * k, float(c[2]) * k, 0.0, TAU, 24, colour, width, true)

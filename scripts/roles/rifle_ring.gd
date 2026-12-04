class_name RifleRing
extends Node2D
# Lane deadeye: the Long Rifle's charge on the Deadeye's own crosshair (brief 1, "Own HUD"). A ring round the scope
# crosshair that fills clockwise from the top while the charge fills, with a notch at the bottom (50 %: from here the
# scope glints) and a change of colour and weight at 100 %: "full ring = KO" (ruling R-5). The HUD calls follow() once
# a frame; the ring lives as a child of the crosshair, as ArmsRangeCue does, outside that cue's ring.

const NODE_NAME := "RifleRing"
const RING_PAD := 12.0 ## px between the crosshair's ticks and the ring (ArmsRangeCue's ring is at 5)
const WIDTH := 3.0
const POINTS := 48
const FULL_COLOR := Color("ffd98a") ## kit.PALETTE glass_warm: the glint's own colour

var charge := 0.0
var radius := 20.0

## The HUD hook: shows the charge of `unit` (the local player) round `crosshair`
static func follow(crosshair: Control, unit: BaseCharacter) -> void:
	var ring := crosshair.get_node_or_null(NODE_NAME) as RifleRing
	if ring == null:
		ring = RifleRing.new()
		ring.name = NODE_NAME
		crosshair.add_child(ring)
	var gap: float = float(crosshair.get(&"gap")) if crosshair.get(&"gap") != null else 6.0
	ring.show_for(RifleCharge.of(unit) if unit and unit.is_inside_tree() else 0.0, gap + Crosshair.TICK_LENGTH + RING_PAD)

func show_for(share: float, ring_radius: float) -> void:
	visible = share > 0.0
	if not is_equal_approx(share, charge) or not is_equal_approx(ring_radius, radius):
		charge = share
		radius = ring_radius
		queue_redraw()

func is_full() -> bool:
	return charge >= 1.0

## The colour of the filled arc now
func colour() -> Color:
	return FULL_COLOR if is_full() else Crosshair.COLOR

func _draw() -> void:
	if charge <= 0.0:
		return
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, POINTS, Color(Crosshair.OUTLINE, 0.4), WIDTH + 2.0, true) # the track
	draw_arc(Vector2.ZERO, radius, -PI * 0.5, -PI * 0.5 + TAU * charge, maxi(4, int(POINTS * charge)), colour(), WIDTH + (1.5 if is_full() else 0.0), true)
	draw_line(Vector2(0.0, radius - 4.0), Vector2(0.0, radius + 4.0), Crosshair.OUTLINE, 2.0) # 50 %: the glint starts

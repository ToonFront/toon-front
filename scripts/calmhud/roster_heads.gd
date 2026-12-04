class_name RosterHeads
extends Control
# One small head per player slot of each side, in the top banner (lane calmhud, pillar 8 goal 6): the own side's
# heads from the left edge, the foe's from the right. A living unit is a head in its team colour with two eyes; a
# fallen one is grey with crossed eyes; a bot wears a little antenna. The player's own head has a white rim. No
# text, so nothing to decode, and one drawn element for both sides (no Control per head).

## 15 canvas units = 16 px at 1366x768: at 12 the heads read as dots (main ruling 14b)
const HEAD_PX: float = 15.0
const STEP_PX: float = 21.0
## A big side's heads stand closer, and what still does not fit beside the flag badges is a count ("+4"): no head and no
## count ever meets a badge (lane playui, P10: the siege's horde stood on badge C)
const TIGHT_PX: float = 18.0
const BADGE_GAP: float = 6.0
const MORE_PX: int = 14
const MORE_W: float = 30.0
const DEAD := Color(0.45, 0.47, 0.5, 0.9)
const RIM := Color(0.05, 0.06, 0.08, 0.85)
const EYE := Color(0.05, 0.06, 0.08)
const OWN_RIM := Color(1.0, 1.0, 1.0)

## [{team, alive, bot, own}] per slot, blue first, in the order the units joined; rebuilt each frame it changes
var slots: Array = []
var _player: Node = null
## The roster is read 5 times a second, not each frame (the HUD's frame time is a goal of this lane)
const READ_EVERY_S: float = 0.2
var _wait: float = 0.0
var _last_room: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func set_player(player: Node) -> void:
	_player = player

func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = READ_EVERY_S
	if not is_instance_valid(_player):
		_player = null
	var next: Array = []
	for team in [BaseCharacter.Team.BLUE, BaseCharacter.Team.RED]:
		for n in get_tree().get_nodes_in_group("characters"):
			var u := n as BaseCharacter
			if u == null or u.team != team:
				continue
			next.append({"team": team, "alive": not u.health_component.is_dead, "bot": BotTag.is_bot(u), "own": u == _player,
				"ready": MomentBanner.ready_tag(u, _player)}) # lane moments (M-2): a mate's full Q, "" for a foe
	var room := _room()
	if next != slots or room != _last_room:
		slots = next
		_last_room = room
		queue_redraw()

## How wide one side's part of the row is: up to the flag badges on screen, else half the row
func _room() -> float:
	var edge := size.x * 0.5
	var flags := get_node_or_null("../FlagsContainer") as Control
	if flags and flags.visible:
		for badge: Control in flags.get_children():
			if badge.visible:
				edge = minf(edge, badge.global_position.x - global_position.x)
	return edge - BADGE_GAP

## One side as drawn: {heads: the slots that show, step, more: how many only the count tells}
func _side(units: Array, room: float) -> Dictionary:
	var step := STEP_PX if (units.size() - 1) * STEP_PX + HEAD_PX <= room else TIGHT_PX
	var fit := floori((room - HEAD_PX) / step) + 1
	if units.size() <= fit:
		return {"heads": units, "step": step, "more": 0}
	fit = maxi(1, floori((room - MORE_W - HEAD_PX) / step) + 1)
	# the own head and the living keep their place; the rest are the count
	var show := units.filter(func(s: Dictionary) -> bool: return s.own) + units.filter(func(s: Dictionary) -> bool: return s.alive and not s.own) \
		+ units.filter(func(s: Dictionary) -> bool: return not s.alive and not s.own)
	return {"heads": show.slice(0, fit), "step": step, "more": units.size() - fit}

## Both sides: [own, foe], each _side() with its room
func _sides() -> Array:
	if not is_instance_valid(_player): # the player node is freed between matches; never test a freed instance
		_player = null
	var own_team: int = (_player as BaseCharacter).team if _player is BaseCharacter else BaseCharacter.Team.BLUE
	var room := _room()
	return [_side(slots.filter(func(s: Dictionary) -> bool: return int(s.team) == own_team), room),
		_side(slots.filter(func(s: Dictionary) -> bool: return int(s.team) != own_team), room)]

## The head rects as drawn: [[slot, Rect2]] (a test reads them)
func head_rects() -> Array:
	var out: Array = []
	var y := (size.y - HEAD_PX) * 0.5
	var sides := _sides()
	for i in 2:
		for k in (sides[i].heads as Array).size():
			var along: float = k * float(sides[i].step)
			out.append([sides[i].heads[k], Rect2(along if i == 0 else size.x - HEAD_PX - along, y, HEAD_PX, HEAD_PX)])
	return out

## The counts as drawn: [["+4", Rect2]]
func more_rects() -> Array:
	var out: Array = []
	var sides := _sides()
	for i in 2:
		if int(sides[i].more) > 0:
			var x: float = (sides[i].heads as Array).size() * float(sides[i].step)
			out.append(["+%d" % sides[i].more, Rect2(x if i == 0 else size.x - x - MORE_W, (size.y - HEAD_PX) * 0.5, MORE_W, HEAD_PX)])
	return out

## Where it draws now, on the canvas
func drawn_rects() -> Array:
	return (head_rects() + more_rects()).map(func(pair: Array) -> Rect2: return get_global_transform() * (pair[1] as Rect2))

func _draw() -> void:
	for pair: Array in head_rects():
		var s: Dictionary = pair[0]
		var r: Rect2 = pair[1]
		var c := r.get_center()
		var rad := HEAD_PX * 0.5
		var fill := TeamPalette.color(int(s.team)) if s.alive else DEAD
		if s.bot: # the antenna: a stalk and a knob above the head
			draw_line(c + Vector2(0.0, -rad), c + Vector2(0.0, -rad - 4.0), RIM, 1.5)
			draw_circle(c + Vector2(0.0, -rad - 4.5), 1.6, fill)
		if s.get("ready", "") != "":
			MomentBanner.draw_ready(self, c, rad, s.ready) # lane moments (M-2): the gold rim and the Q's tag
		draw_circle(c, rad + 1.0, OWN_RIM if s.own else RIM)
		draw_circle(c, rad, fill)
		for side: float in [-1.0, 1.0]:
			var e := c + Vector2(side * rad * 0.4, -rad * 0.1)
			if s.alive:
				draw_circle(e, 1.2, EYE)
			else:
				draw_line(e + Vector2(-1.4, -1.4), e + Vector2(1.4, 1.4), EYE, 1.2)
				draw_line(e + Vector2(-1.4, 1.4), e + Vector2(1.4, -1.4), EYE, 1.2)
	var font := get_theme_default_font()
	for pair: Array in more_rects():
		var r: Rect2 = pair[1]
		var at := Vector2(r.position.x, r.position.y + HEAD_PX - 2.0)
		draw_string_outline(font, at, pair[0], HORIZONTAL_ALIGNMENT_CENTER, MORE_W, MORE_PX, 4, RIM)
		draw_string(font, at, pair[0], HORIZONTAL_ALIGNMENT_CENTER, MORE_W, MORE_PX, OWN_RIM)

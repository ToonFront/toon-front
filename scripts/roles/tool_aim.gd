class_name ToolAim
extends RefCounted
# Feature kits, step 1: what button 1 WOULD do along a ray now, without doing it. The design owner found F "broken" for every
# role but the Cook: it was silent. A failed press now says why (RoleLayer shows the reason over the tool cell and
# plays a dull click), and while the tool would work the crosshair shows the role's marker (ToolMark draws it):
#
#   Boarder  hook  over the ledge point the pull goes up to       refused: "No ledge in reach"
#   Lookout  lens  on the nearest enemy the cone holds             refused: "No enemy in the glass"
#   Sapper   wall  the ghost of the wall where it would stand      refused: "No room for sandbags"
#   Cook     pot   the ring where the pot would heal               refused: "No ground for the pot"
#   any      -                                                     "Cooling down N s", "On the rope"
#
# It asks the same planners the tools use (Grapnel.plan, Spyglass.in_view, Sandbags.fit, StewPot.spot), so the marker
# and the tool never disagree. Read-only physics queries: it never changes the sim. The player's screen uses it; bots
# do not need it.

const NO_LEDGE := "No ledge in reach"
const NO_ENEMY := "No enemy in the glass"
const NO_ROOM := "No room for sandbags"
const NO_GROUND := "No ground for the pot"
const ON_ROPE := "On the rope"
const COOLING := "Cooling down %d s"

## {ok: bool, reason: String ("" when ok), mark: StringName (&"" when not ok), at: Vector3, xform: Transform3D}
static func check(state: RoleState, origin: Vector3, direction: Vector3) -> Dictionary:
	var out := {"ok": false, "reason": "", "mark": &"", "at": Vector3.ZERO, "xform": Transform3D.IDENTITY}
	if state == null or state.role == null or state.unit == null or state.unit.health_component.is_dead:
		return out
	if state.pull != null:
		out.reason = ON_ROPE
		return out
	if state.tool_cooldown > 0.0:
		out.reason = COOLING % ceili(state.tool_cooldown)
		return out
	return where(state, origin, direction, out)

## The role's own half of check(): the cooldown not asked
static func where(state: RoleState, origin: Vector3, direction: Vector3, out: Dictionary = {}) -> Dictionary:
	if out.is_empty():
		out = {"ok": false, "reason": "", "mark": &"", "at": Vector3.ZERO, "xform": Transform3D.IDENTITY}
	var unit := state.unit
	var dir := direction.normalized()
	match state.role.id:
		&"boarder":
			var path := Grapnel.plan(unit, origin, dir)
			if path.is_empty():
				out.reason = NO_LEDGE
				return out
			var top: Vector3 = path[0]
			for p in path:
				if p.y > top.y + 0.01:
					top = p
			out.at = top
			out.mark = &"hook"
		&"lookout":
			var found := Spyglass.in_view(unit, origin, dir)
			if found.is_empty():
				out.reason = NO_ENEMY
				return out
			var best: BaseCharacter = found[0]
			for other in found:
				if other.global_position.distance_squared_to(origin) < best.global_position.distance_squared_to(origin):
					best = other
			out.at = best.global_position + Vector3(0.0, 1.1, 0.0)
			out.mark = &"lens"
		&"sapper":
			var xform: Variant = Sandbags.fit(unit, dir)
			if xform == null:
				out.reason = NO_ROOM
				return out
			out.xform = xform
			out.at = (xform as Transform3D).origin
			out.mark = &"wall"
		&"cook":
			var at: Variant = StewPot.spot(unit)
			if at == null:
				out.reason = NO_GROUND
				return out
			out.at = at
			out.mark = &"pot"
		_:
			return out
	out.ok = true
	return out

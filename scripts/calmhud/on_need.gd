class_name OnNeed
extends RefCounted
# A HUD line shown on need (lane calmhud, pillar 8 "fewer elements"): it appears when what it says changes, stays
# HOLD_SECONDS, then fades out. The text stays current while hidden, so a test or a reader of the node still sees it.

const HOLD_SECONDS: float = 5.0
const FADE_SECONDS: float = 0.5
const _META: StringName = &"calmhud_on_need"

## Shows `item` now and fades it after `hold` seconds; a new call restarts the clock
static func flash(item: CanvasItem, hold: float = HOLD_SECONDS) -> void:
	if item == null or not item.is_inside_tree():
		return
	var old: Variant = item.get_meta(_META) if item.has_meta(_META) else null
	if old is Tween and (old as Tween).is_valid():
		(old as Tween).kill()
	item.modulate.a = 1.0
	if NetServer.lean: # the HUD is off there and its tweens never end (feature leaks)
		return
	var t := item.create_tween()
	t.tween_property(item, "modulate:a", 0.0, FADE_SECONDS).set_delay(hold)
	item.set_meta(_META, t)

## Flashes `item` when `text` differs from what it showed last
static func on_change(item: CanvasItem, text: String, hold: float = HOLD_SECONDS) -> void:
	if item == null or str(item.get_meta(&"calmhud_last", "")) == text:
		return
	item.set_meta(&"calmhud_last", text)
	flash(item, hold)

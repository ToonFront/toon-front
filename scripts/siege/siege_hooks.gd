class_name SiegeHooks
extends RefCounted
## The character chain (player.gd, bot_brain.gd) reaches Harbour Siege only through these callables, as it reaches the
## mule cart through RideHooks (scripts/vehicles/ride_hooks.gd). HarbourSiegeMode sets them when its script loads.
## Naming a Siege* class from the chain would close a load cycle (they name GameManager). Unset, or no siege running:
## nothing happens, and both calls answer false.

static var bot_think: Callable = Callable() ## (brain, seen, delta) -> bool: true while a siege rule drives the bot (a carrier, a reviver)
static var revive: Callable = Callable() ## (unit) -> bool: true when `unit`'s USE press went to a downed mate in reach (a revive started)


static func think(brain: Object, seen: Object, delta: float) -> bool:
	return bot_think.is_valid() and bool(bot_think.call(brain, seen, delta))

static func reviving(unit: Object) -> bool:
	return revive.is_valid() and bool(revive.call(unit))

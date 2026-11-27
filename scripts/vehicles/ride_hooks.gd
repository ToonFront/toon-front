class_name RideHooks
extends RefCounted
## The character chain (player.gd, bot_brain.gd) reaches the mule cart only through these callables. CartDepot sets
## them when its script loads. Naming CartDepot or CartBot from the chain closes a load cycle, because CartDepot names
## GameManager and the Net classes (merge of feature cart, 2026-11-23). Unset: no carts in this world, nothing happens.

static var use: Callable = Callable() ## (unit) -> String: on or off a cart seat, a keg taken or placed
static var bot_think: Callable = Callable() ## (brain, seen, delta) -> bool: true while the bot is on or bound for a cart
static var bot_forget: Callable = Callable() ## (brain): drop the bot's claim on a cart seat


static func think(brain: Object, seen: Object, delta: float) -> bool:
	return bot_think.is_valid() and bool(bot_think.call(brain, seen, delta))

class_name SiegeTuning
extends RefCounted
# Harbour Siege's numbers in one place (GAME_DESIGN 9.3; feature siege, M8). Two tiers: Deckhand and Bosun. The tier
# is match config: NetBoot.options["siege"] ("deckhand" | "bosun"; a room option, the page's ?siege=), default
# Deckhand. The crew's own bots ("allies") have a sheet of their own: options["allies"], default the tier's.

const DECKHAND := &"deckhand"
const BOSUN := &"bosun"
const TIERS: Array[StringName] = [DECKHAND, BOSUN]
const NAMES := {DECKHAND: "Deckhand", BOSUN: "Bosun"}

## The bot sheet of each tier's enemies, and of each tier's allies (the crew's bots)
const ENEMY_SHEET := {DECKHAND: "res://data/bots/easy.tres", BOSUN: "res://data/bots/normal.tres"}
const ALLY_SHEET := {DECKHAND: "res://data/bots/normal.tres", BOSUN: "res://data/bots/hard.tres"}
## The horde sheet of each tier: the plain wave enemies, weaker and more of them (SiegeHorde; carriers and the boss
## wave wear ENEMY_SHEET)
const HORDE_SHEET := {DECKHAND: "res://data/bots/horde_deckhand.tres", BOSUN: "res://data/bots/horde_bosun.tres"}

## The crew and the enemy pool. The pool is benched (dead, off the map) until the Director fields one of its bots.
const CREW := 4
const POOL := 10

## The run (9.3): 3 rounds of 3 waves and a boss wave; a wave lasts 60-80 s (drawn from the match RNG), a boss wave
## BOSS_SECONDS; a BREAK_SECONDS break after every wave (the salvage shop, a free respec). The break after a boss
## wave carries the extraction vote. 3 x (3 x 70 + 60) + 11 x 20 = 1030 s: a run of about 17 min, as 9.3 says.
const ROUNDS := 3
const WAVES_PER_ROUND := 3 # and one boss wave
const WAVE_SECONDS := Vector2(60.0, 80.0)
const BOSS_SECONDS := 60.0
const BREAK_SECONDS := 20.0
## A wave lost (3 flags lost, or the whole crew down at once) is played again once; lost again, the run is lost
const RESTARTS_PER_WAVE := 1

## Salvage (the crew's, one pot for all, 9.3): an enemy down, a carrier down, a wave held, a boss wave held
const SALVAGE_KILL := 10
const SALVAGE_CARRIER := 25
const SALVAGE_WAVE := 40
const SALVAGE_BOSS := 100
## Seconds a downed enemy lies on the field before it goes back to the bench (its fall plays out)
const BENCH_AFTER_S := 3.0

static func tier() -> StringName:
	NetBoot.parse()
	var asked := StringName(str(NetBoot.options.get("siege", DECKHAND)))
	return asked if TIERS.has(asked) else DECKHAND

static func ally_tier() -> StringName:
	var asked := StringName(str(NetBoot.options.get("allies", tier())))
	return asked if TIERS.has(asked) else tier()

static func enemy_sheet() -> BotDifficulty:
	return load(ENEMY_SHEET[tier()]) as BotDifficulty

static func ally_sheet() -> BotDifficulty:
	return load(ALLY_SHEET[ally_tier()]) as BotDifficulty

static func horde() -> SiegeHorde:
	return load(HORDE_SHEET[tier()]) as SiegeHorde

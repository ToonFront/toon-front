class_name SiegeHorde
extends Resource
# The horde sheet (design note 5, 2026-11-23): Harbour Siege is "the co-op horde" (GAME_DESIGN 9.3). Four crew
# against waves of equal soldiers lose by Lanchester's square law (strength = N^2 x dps x hp), and fewer enemies make a
# dull skirmish. So the crew are the heroes and the plain WAVE enemies are fodder: weaker one by one, more of them on
# the field. Carriers (they walk a keg to a flag) and the boss wave keep the tier's full sheet and full health.
# One sheet a tier: data/bots/horde_deckhand.tres, data/bots/horde_bosun.tres (SiegeTuning.HORDE_SHEET). The values
# came from a numbers probe (PROGRESS.md, "Lanchester table"): the crew's strength ratio a wave aims at about
# 1.6-2.0 on Deckhand and 1.15-1.35 on Bosun.

## The tier's full enemy sheet: the horde's starting point (its senses, movement and tactics stay as they are).
@export var base: BotDifficulty = null
## The least health a horde enemy has (design note 6, 2026-11-23). D20's no-one-shot rule (RoleCombat.MIN_HEALTH 80)
## binds ROLES; a horde wave enemy is not a role, so a good headshot may drop one: a horde that falls fast reads as a
## horde. At 50 a rifle shot (55 torso) or a close blunderbuss blast (8 x 9) drops one; the pistol (20/30) and the
## SMG (11/15) still take a burst, so the crew's sidearms still fight a fight.
const MIN_HEALTH := 50.0

## Health a horde enemy gets, as a share of its role's (RoleCombat), never under MIN_HEALTH. Design note 6 prefers
## this lever to wider aim: bots that miss by a metre read as dumb.
@export var hp_scale: float = 0.7
## Seconds added to the base sheet's reaction (new target to first shot): the crew gets the first shot of a fight.
@export var reaction_add: float = 0.5
## Metres of aim noise (the base sheet's aim_error_radius is replaced): fodder sprays, so a crew member in the open
## loses health slowly to one enemy and fast only to many.
@export var aim_error_radius: float = 1.0
## Enemies up at once (the Director's cap; a boss wave adds 2). Weaker units allow a higher cap: more on screen.
@export var alive_cap: int = 5

var _sheet: BotDifficulty = null

## The bot sheet a horde enemy wears: the base with the slower first shot and the wider aim
func sheet() -> BotDifficulty:
	if _sheet == null:
		_sheet = base.duplicate() as BotDifficulty
		_sheet.display_name = "%s horde" % base.display_name
		_sheet.reaction_time = base.reaction_time + Vector2(reaction_add, reaction_add)
		_sheet.aim_error_radius = aim_error_radius
	return _sheet

## A horde enemy's health for a role's `role_hp`
func health(role_hp: float) -> float:
	return maxf(MIN_HEALTH, role_hp * hp_scale)

## Dresses a freshly fielded enemy: the horde's sheet and health (`horde`), else the tier's full sheet and the role's
## full health (a carrier, the boss wave). Pool bots are fielded again and again, so every fielding sets both.
func dress(unit: BaseCharacter, horde: bool) -> void:
	var brain := unit.get_node_or_null("BotBrain") as BotBrain
	if brain:
		brain.difficulty = sheet() if horde else base
	var role := Roles.of(unit)
	var role_hp := float(RoleCombat.of(role.id).get("health", 100.0)) if role and not RoleBody.neutral else 100.0
	var hc := unit.health_component
	hc.max_hp = health(role_hp) if horde else role_hp
	hc.current_hp = hc.max_hp
	hc.health_changed.emit(hc.current_hp, hc.max_hp)

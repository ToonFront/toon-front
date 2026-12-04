class_name BotSenses
# Lane moments, M-24 (2026-12-03): what the Pepper Pot does to a BOT's own senses. A peppered human sees the
# puff and the tears, and its rounds spread KitAbilities.PEPPER_SPREAD wider; a bot's miss comes mostly from its
# sheet's aim error (BotDifficulty.aim_error_radius), which the pepper did not touch, so a peppered bot fought as well
# as a clear one (the paired duel, tools/rolecheck/debuff_duel.gd). Here the pepper reaches the bot's decisions:
#   the sneeze   when the pepper first takes a bot, its next shot waits SNEEZE_S (BotBrain._reaction_timer)
#   the tears    while peppered, its aim point gets a second error, (PEPPER_AIM - 1) x its sheet's aim error
#   the haze     while peppered, it sees no foe beyond PEPPER_SIGHT_M (its reach; a far target is dropped)
# Server side only (the bots run there); no random number is drawn while no bot is peppered, so a match without a
# pepper plays exactly as before. One-line hooks in bot_brain.gd call this file.

const SNEEZE_S: float = 0.6
const PEPPER_AIM: float = 3.0
const PEPPER_SIGHT_M: float = 10.0
const _META := &"bot_senses_peppered"

static func peppered(brain: BotBrain) -> bool:
	var st := Roles.state(brain.bot_character)
	return st != null and st.pepper_left > 0.0

## Each physics frame of a live bot: the sneeze when the pepper first takes it
static func tick(brain: BotBrain) -> void:
	var now := peppered(brain)
	if now and not brain.get_meta(_META, false):
		brain._reaction_timer = maxf(brain._reaction_timer, SNEEZE_S)
	if now or brain.has_meta(_META):
		brain.set_meta(_META, now)

## The point a bot fires at: unchanged unless it is peppered, then a second error round it
static func aim(brain: BotBrain, point: Vector3) -> Vector3:
	if not peppered(brain):
		return point
	var r := brain.difficulty.aim_error_radius * (PEPPER_AIM - 1.0)
	return point + Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)).limit_length(1.0) * r

## The reach a bot fights in: RoleBot.reach, at most PEPPER_SIGHT_M while peppered
static func reach(brain: BotBrain) -> float:
	var r := RoleBot.reach(brain)
	return minf(r, PEPPER_SIGHT_M) if peppered(brain) else r

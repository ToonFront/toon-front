class_name JuiceVerbs
extends RefCounted
# Joke verbs for the kill feed (lane juice): each weapon's gag and each kit tool has at least three, and no verb is
# used twice in a row anywhere in the feed. Rotates through its list (no RNG: presentation never touches the match RNG).

const HEAD := ["bonked", "beaned", "capped", "conked"]
## gag id (KillGags.WEAPON_GAGS values, KillGags.TOOL_GAGS values, KillGags.PLAIN) -> verbs
const BY_GAG := {
	&"blunderbuss_blowback": ["blew away", "sent packing", "peppered"],
	&"keg_skyhigh": ["parcelled", "sent sky-high", "uncorked"],
	&"rifle_zip": ["zipped", "pinned", "plinked"],
	&"pepper_corkscrew": ["riddled", "corkscrewed", "sprinkled"],
	&"pug_bounce": ["bopped", "bounced", "booped"],
	&"grapnel_twang": ["hooked", "reeled in", "twanged"],
	&"spyglass_pop": ["spotted", "eyeballed", "popped"],
	&"ladle_bell": ["ladled", "dinged", "served"],
	&"sandbag_whump": ["sandbagged", "whumped", "flattened"],
	&"plain_arc": ["dropped", "toppled", "knocked flat"],
}

static var _last: String = ""
## list key -> next index. Lane fuse: every list has its key from the start, so the rotation never grows in a
## session (leak_soak watches it: a lazily added key read as a leak whenever a weapon's gag first came up in match 4).
static var _turn: Dictionary = _all_turns()

static func _all_turns() -> Dictionary:
	var out := {str(HEAD): 0}
	for list: Array in BY_GAG.values():
		out[str(list)] = 0
	return out

## The verbs a kill by `killer` (its weapon now) may use
static func verbs_for(killer: Node, headshot: bool) -> Array:
	if headshot:
		return HEAD
	var gag: StringName = KillGags.gag_for(KillGags.weapon_id_of(killer)) if killer else KillGags.PLAIN
	return BY_GAG.get(gag, BY_GAG[KillGags.PLAIN])

## The next verb for this kill: never the same as the verb before it
static func pick(killer: Node, headshot: bool) -> String:
	var list: Array = verbs_for(killer, headshot)
	var key := str(list)
	var i: int = _turn.get(key, 0)
	if list[i % list.size()] == _last:
		i += 1
	var verb: String = list[i % list.size()]
	_turn[key] = i + 1
	_last = verb
	return verb

static func all() -> Array:
	var out: Array = HEAD.duplicate()
	for list: Array in BY_GAG.values():
		out.append_array(list)
	return out

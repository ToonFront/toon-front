class_name CommanderCast
extends RefCounted
# The two commanders (GAME_DESIGN 1.2 and 4): who they are, which team each leads, how each sounds and looks on the
# radio card. Every match has both, one a side: Commodore Puddifoot (Marines, from a bathtub on the flagship) and
# Aunt Rook (Smugglers, landlady of the Leaky Kettle). The plain announcer of Test 1 (16.1, 1.4) is no character: it
# has the faction's radio title and a voice on one note.

const PUDDIFOOT := "puddifoot"
const ROOK := "rook"

## id -> who. `voice`: the gibberish voice (GibberishVoice): base pitch, pitch steps in semitones (0 = one note), and
## the wave (square: pompous and brassy; triangle: warm and quick; sine: plain)
const CAST := {
	PUDDIFOOT: {"team": 0, "name": "Commodore Puddifoot", "faction": "Marines",
		"voice": {"base_hz": 135.0, "steps": [-4.0, -2.0, 0.0, 3.0, 5.0], "wave": "square"}},
	ROOK: {"team": 1, "name": "Aunt Rook", "faction": "Smugglers",
		"voice": {"base_hz": 300.0, "steps": [-5.0, -2.0, 0.0, 2.0, 4.0, 7.0], "wave": "triangle"}},
}
const ANNOUNCER_VOICE := {"base_hz": 205.0, "steps": [0.0], "wave": "sine"}
## Words a commander never says: the Smugglers never say "smuggling" ("the parcels"); "Free Traders" is the
## Smugglers' own word for themselves, never the Marines' (GAME_DESIGN 4)
const NEVER_SAYS := {PUDDIFOOT: ["free trader"], ROOK: ["smuggl"]}
## A place a commander calls by another name, where a line's slots are filled (CommanderLines.fill_slots): the
## Smugglers never say "smuggling", so Aunt Rook calls Smugglers' Wharf "the Wharf"
const PLACE_ALIAS := {ROOK: {"Smugglers' Wharf": "the Wharf"}}

## A slot value as this commander says it: its place alias if it has one, with a capital at a sentence start
static func spoken(id: String, value: Variant, sentence_start: bool = false) -> String:
	var out := str((PLACE_ALIAS.get(id, {}) as Dictionary).get(str(value), value))
	return out.left(1).to_upper() + out.substr(1) if sentence_start else out

static func ids() -> Array:
	return CAST.keys()

## The commander of a team (BaseCharacter.Team), "" for none
static func of_team(team: int) -> String:
	for id: String in CAST:
		if CAST[id].team == team:
			return id
	return ""

static func team_of(id: String) -> int:
	return int(CAST[id].team) if CAST.has(id) else -1

static func display_name(id: String) -> String:
	return str(CAST[id].name) if CAST.has(id) else ""

static func faction(team: int) -> String:
	var id := of_team(team)
	return str(CAST[id].faction) if id != "" else ""

## The faction colour on this screen (the badge colours, through the player's colour preset)
static func colour(team: int) -> Color:
	return TeamPalette.shade(FlagBadge.BLUE_COLOR if team == 0 else FlagBadge.RED_COLOR, team)

## The voice a line is spoken in: the commander's own, or the plain announcer's
static func voice_of(id: String, announcer: bool) -> Dictionary:
	if announcer or not CAST.has(id):
		return ANNOUNCER_VOICE
	return CAST[id].voice

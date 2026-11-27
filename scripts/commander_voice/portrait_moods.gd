class_name PortraitMoods
extends RefCounted
# The commander's mood on the radio card (lane portrait, showpiece pillar 1, rubric C5): the ONE table that maps a line
# (its deed or its moment) to one of the six moods, and what each mood does to the puppet's face and which prop gag
# it plays. Display only: nothing here is read by the sim or the server.
#
# A line's mood: its deed (DEED_MOOD) when it has one, else its moment (MOMENT_MOOD), else DEFAULT. On the deed ladder's
# top rung (step 4) a smug or plotting commander turns proud: he has run out of calm. A feud gloat is smug, a grumble sulks.

const MOODS: Array[String] = ["smug", "furious", "plotting", "panicking", "proud", "sulking"]
const DEFAULT := "smug"

## Chatter moments (CommanderLines.MOMENTS), from the speaking commander's side
const MOMENT_MOOD := {
	"match_start": "plotting",
	"memory_crew": "proud",
	"memory_rival": "plotting",
	"plan_attack": "plotting",
	"plan_flank": "plotting",
	"plan_regroup": "panicking",
	"plan_guard": "plotting",
	"flag_taken": "proud",
	"flag_lost": "furious",
	"enemy_took": "furious",
	"bleeding": "panicking",
	"pressing": "smug",
	"tickets_low": "panicking",
	"enemy_tickets_low": "smug",
	"crew_down": "sulking",
	"feud_gloat": "smug",
	"feud_grumble": "sulking",
}

## The player's deeds (DeedLines.DEEDS): the own commander answers them
const DEED_MOOD := {
	"first_blood": "proud",
	"kill_close": "smug",
	"kill_long": "proud",
	"kill_head": "smug",
	"kill_double": "proud",
	"kill_triple": "proud",
	"kill_streak": "smug",
	"kill_keg": "smug",
	"kill_clutch": "proud",
	"kill_revenge": "furious",
	"kill_air": "smug",
	"shutdown": "proud",
	"flag_solo": "proud",
	"flag_team": "proud",
	"flag_defend": "plotting",
	"flag_save": "panicking",
	"bandage": "sulking",
	"tool": "plotting",
	"cart_wreck": "furious",
	"silly_death": "sulking",
}

## The face of each mood, in the puppet's source pixels (portrait_puppet.gd draws it):
##   brow_in   the inner brow ends, up (+) or down (-); brow_up  both brows raised (the puppet draws both at 2x)
##   lids      [left, right] top lid cover, 0 open .. 1 shut; eye  eye white scale (panicking: wide)
##   mouth     the rest shape: "smile", "grin", "frown", "flat", "o", "smirk"
##   tilt      head tilt in degrees (8+ apart where moods differ); motion  the mood's own head loop (portrait_puppet.gd
##             head_xf: sway, shake, wobble, lean, bounce, sag)
##   flush     cheek flush alpha; pupil  pupil scale (panicking: pin pupils); tint  the head's and body's modulate
const FACE := {
	"smug": {"brow_in": -1.0, "brow_up": 1.0, "lids": [0.5, 0.5], "mouth": "smirk", "tilt": -8.0, "motion": "sway", "flush": 0.0, "pupil": 1.0, "eye": 1.0, "tint": Color(1.0, 0.97, 0.9)},
	"furious": {"brow_in": -5.0, "brow_up": -2.0, "lids": [0.3, 0.3], "mouth": "frown", "tilt": 0.0, "motion": "shake", "flush": 0.8, "pupil": 0.8, "eye": 1.0, "tint": Color(1.0, 0.72, 0.66)},
	"plotting": {"brow_in": -3.5, "brow_up": 0.0, "lids": [0.85, 0.55], "mouth": "smirk", "tilt": 9.0, "motion": "lean", "flush": 0.0, "pupil": 1.0, "eye": 1.0, "tint": Color(0.82, 0.8, 0.95)},
	"panicking": {"brow_in": 4.5, "brow_up": 4.0, "lids": [0.0, 0.0], "mouth": "o", "tilt": 0.0, "motion": "wobble", "flush": 0.0, "pupil": 0.45, "eye": 1.4, "tint": Color(1.0, 1.0, 0.86)},
	"proud": {"brow_in": 1.5, "brow_up": 2.5, "lids": [0.2, 0.2], "mouth": "grin", "tilt": 0.0, "motion": "bounce", "flush": 0.35, "pupil": 1.0, "eye": 1.0, "tint": Color(1.0, 1.0, 1.0)},
	"sulking": {"brow_in": 3.0, "brow_up": -1.0, "lids": [0.6, 0.6], "mouth": "frown", "tilt": 18.0, "motion": "sag", "flush": 0.0, "pupil": 1.0, "eye": 1.0, "tint": Color(0.74, 0.78, 0.86)},
}

## The backdrop of each mood, painted inside the portrait's oval behind the head and in front of the painted room
## (portrait_backdrop.gd): a top-to-bottom colour field and one flat shape set, so a mood reads in a glance at card size
##   top, bottom  the field's colours; shape  sparkle (slow twinkles), burst (turning red wedges), spot (a candle glow from
##   below), zigzag (a jagged yellow flash), sky (gold rays and bunting), rain (falling streaks)
const BACKDROP := {
	"smug": {"top": Color("f6d27c"), "bottom": Color("e3a03e"), "shape": "sparkle"},
	"furious": {"top": Color("e0402e"), "bottom": Color("8e1812"), "shape": "burst"},
	"plotting": {"top": Color("141a33"), "bottom": Color("2a3360"), "shape": "spot"},
	"panicking": {"top": Color("fffbe0"), "bottom": Color("f4efc8"), "shape": "zigzag"},
	"proud": {"top": Color("6fbdf0"), "bottom": Color("c4ecff"), "shape": "sky"},
	"sulking": {"top": Color("5d6676"), "bottom": Color("7d8794"), "shape": "rain"},
}

## The prop gag each mood plays, per commander (portrait_puppet.gd: Gag nodes named "Gag_<mood>")
const GAG := {
	"puddifoot": {
		"smug": "duck_squeak", # the rubber duck pops up, bobs and squeaks
		"furious": "bath_boil", # the bath boils: big bubbles, steam from the ears
		"plotting": "telescope", # the telescope comes up to the narrowed eye, with a glint
		"panicking": "boat_sink", # the toy boat noses under the foam with a splash, sweat drops fly
		"proud": "medal_pin", # a big gold medal swings on the beard, a gold star pops
		"sulking": "rain_cloud", # a small cloud rains on the hat; he sinks into the bath
	},
	"rook": {
		"smug": "rag_polish", # the counter rag polishes the kettle, with a shine
		"furious": "kettle_boil", # the kettle boils over: the lid rattles, steam jets
		"plotting": "spyglass_glint", # the spyglass glints, she winks
		"panicking": "kettle_whistle", # the kettle shrieks steam, sweat drops fly
		"proud": "steam_heart", # the kettle steams a heart
		"sulking": "rag_droop", # the rag droops over the kettle, a small rain cloud
	},
}

## The mood of a line shown on the card (an entry of RadioCard.history or CommanderVoice.hear)
static func mood_for(entry: Dictionary) -> String:
	var mood := _base_mood(entry)
	if int(entry.get("step", 0)) >= 4 and mood in ["smug", "plotting"]:
		return "proud"
	return mood

static func _base_mood(entry: Dictionary) -> String:
	var deed := str(entry.get("deed", ""))
	if DEED_MOOD.has(deed):
		return DEED_MOOD[deed]
	var moment := str(entry.get("moment", ""))
	if MOMENT_MOOD.has(moment):
		return MOMENT_MOOD[moment]
	if moment.begins_with(DeedLines.PREFIX) and DEED_MOOD.has(moment.trim_prefix(DeedLines.PREFIX)):
		return DEED_MOOD[moment.trim_prefix(DeedLines.PREFIX)]
	return DEFAULT

static func gag_for(commander: String, mood: String) -> String:
	return str((GAG.get(commander, {}) as Dictionary).get(mood, ""))

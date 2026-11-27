class_name PlayerNames
extends RefCounted
# Every player's name is made here, never typed: "Adjective Noun NN" ("Plucky Puffin 42"). The match server gives one
# to each player that joins and ignores whatever text a client sends (scripts/safety/safety_server.gd); offline the
# player gets one per session. No free-text name reaches another screen, so there is nothing to moderate.
#
# The word lists are our own: plain words, no real brands, people, characters or slang. A word that is mainly a name
# (a brand, a person, a game or cartoon character) stays out even when it is also a common word. A short filter
# catches what two clean words can still say together (BLOCKED_PAIRS), a bad run of letters across the two words
# (BLOCKED_FRAGMENTS) and numbers with a hate-symbol meaning (BLOCKED_NUMBERS). tests/suites/safety.gd draws every
# combination through the filter.
#
# Bots keep their own one-word names (GameManager); a generated name never looks like one, and has no tag in it.
#
# The callsign (feature party, rubric D5): the player picks 1 of 3 names this file made for the device (options(seed));
# the pick is `callsign`, the name offline and the one HELLO asks for. It is still never typed: the server keeps a
# HELLO name only when is_generated() accepts it (SafetyServer.name_for), so the filter above is the only gate.

const ADJECTIVES: Array[String] = ["Bold", "Bouncy", "Brave", "Breezy", "Bright", "Bubbly", "Busy", "Cheery", "Chirpy",
	"Clever", "Comfy", "Cosy", "Crafty", "Daring", "Eager", "Fizzy", "Friendly", "Frosty", "Gentle", "Giddy", "Handy",
	"Happy", "Hasty", "Jolly", "Jumpy", "Keen", "Kind", "Lively", "Loyal", "Lucky", "Mighty", "Nifty", "Nimble", "Noble",
	"Plucky", "Polite", "Quick", "Quirky", "Rapid", "Shiny", "Sleepy", "Snappy", "Snug", "Speedy", "Spotty", "Spry",
	"Steady", "Stripy", "Sturdy", "Tidy", "Tiny", "Toasty", "Trusty", "Wiggly", "Witty", "Wobbly", "Zesty"]
const NOUNS: Array[String] = ["Acorn", "Albatross", "Anemone", "Badger", "Barnacle", "Beacon", "Biscuit", "Bucket", "Buoy",
	"Conch", "Coral", "Cormorant", "Crab", "Cricket", "Dolphin", "Dumpling", "Ferret", "Gannet", "Gull", "Hedgehog",
	"Heron", "Kelp", "Kite", "Lantern", "Lighthouse", "Limpet", "Lobster", "Mackerel", "Magpie", "Moose", "Narwhal",
	"Noodle", "Otter", "Owl", "Oyster", "Paddle", "Parrot", "Pebble", "Pelican", "Plover", "Pudding", "Puffin", "Quail",
	"Raft", "Rowboat", "Sandcastle", "Sardine", "Scallop", "Seagull", "Seahorse", "Shrimp", "Snail", "Sprat", "Squid",
	"Starfish", "Tadpole", "Teapot", "Tortoise", "Tugboat", "Turnip", "Turtle", "Waffle", "Walrus", "Whale", "Wombat"]
## Two clean words that read badly together: sexual, a taunt about a body, a real organisation's name. The joined
## letters are checked as well (BLOCKED_FRAGMENTS), so "Bold" + "Acorn" is read as "boldacorn" too.
const BLOCKED_PAIRS: Array = [["Tiny", "Shrimp"], ["Spotty", "Dumpling"], ["Wobbly", "Pudding"], ["Hasty", "Pudding"],
	["Tiny", "Noodle"], ["Wiggly", "Noodle"], ["Wobbly", "Noodle"], ["Bouncy", "Dumpling"]]
## Letters that must not appear anywhere in a name once its spaces and digits are gone (lower case): sexual words,
## slurs, hate names, violence. A fragment can span the two words.
const BLOCKED_FRAGMENTS: Array[String] = ["anal", "anus", "arse", "ass", "bitch", "boob", "butt", "chink", "cock", "coon",
	"crap", "cum", "cunt", "damn", "dick", "dildo", "dyke", "fag", "fart", "fuck", "gook", "hitler", "homo", "horny",
	"isis", "jizz", "kike", "kill", "kkk", "milf", "nazi", "nig", "nude", "orgy", "paki", "penis", "piss", "poo", "porn",
	"pube", "puss", "rape", "retard", "sex", "shit", "slut", "spic", "spunk", "suck", "tit", "tranny", "turd", "twat",
	"vagina", "wank", "whore", "dead", "die", "gas", "slave"]
## Digit runs with a hate-symbol, gang or sexual meaning. Checked against ALL the digits of a name joined, so "14" and
## "88" next to each other (1488) are caught however they got there: 14 words, 88 / 1488, 18 (Combat 18), 28 (Blood
## and Honour), 23 and 16 (2316, white power), 33 / 311 (KKK), 43, 83, 109, 13 (MS-13) and 1312, 420, 666, 69.
const BLOCKED_NUMBERS: Array[String] = ["13", "14", "16", "18", "23", "28", "33", "43", "69", "83", "88", "109", "311",
	"420", "666", "1312", "1488", "2316"]
## A name fits the wire's name field (NetProtocol.write_name keeps 24 characters)
const MAX_LENGTH: int = 24

## What this screen calls the own player: the session name offline, the server's name for our seat online
static var own_name: String = ""
static var _session: String = ""
## The callsign the player picked at the door (one of options(); "" = none, then the session's own name)
static var callsign: String = ""
## How many callsigns a device offers
const OPTION_COUNT: int = 3

## The numbers a name ends in, and the fallback's
const NUMBER_RANGE := Vector2i(10, 99)
const FALLBACK_RANGE := Vector2i(100, 999)
const FALLBACK_WORD := "Trooper"

## A fresh name. `taken`: names already in use in the room (the draw avoids them). Every name it can return is one
## of all_names(): tests/suites/safety.gd reads each of them.
static func make(rng: RandomNumberGenerator, taken: Array = []) -> String:
	for attempt in 200:
		var candidate := "%s %s %d" % [ADJECTIVES[rng.randi_range(0, ADJECTIVES.size() - 1)], NOUNS[rng.randi_range(0, NOUNS.size() - 1)],
			rng.randi_range(NUMBER_RANGE.x, NUMBER_RANGE.y)]
		if is_clean(candidate) and not taken.has(candidate):
			return candidate
	# 200 misses in a row: the room is absurdly full. Still a made name, still through the filter
	for attempt in 2000:
		var fallback := "%s %d" % [FALLBACK_WORD, rng.randi_range(FALLBACK_RANGE.x, FALLBACK_RANGE.y)]
		if is_clean(fallback) and not taken.has(fallback):
			return fallback
	return FALLBACK_WORD

## A device's callsign seed, drawn once from the clock (feature party): a seed must not repeat it, or two devices
## would offer the same three callsigns. Never 0 (0 means "not drawn yet" in FrontProfile).
static func new_callsign_seed() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi_range(1, 2147483647)

## The callsigns a device offers: OPTION_COUNT names from make(), distinct, the same for a seed every time
static func options(seed_value: int) -> PackedStringArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out: Array = []
	for i in OPTION_COUNT:
		out.append(make(rng, out))
	return PackedStringArray(out)

## Every name make() can return (before the filter): the word pairs with each number, and the fallback's names
static func all_names() -> PackedStringArray:
	var out := PackedStringArray()
	for adjective in ADJECTIVES:
		for noun in NOUNS:
			for n in range(NUMBER_RANGE.x, NUMBER_RANGE.y + 1):
				out.append("%s %s %d" % [adjective, noun, n])
	for n in range(FALLBACK_RANGE.x, FALLBACK_RANGE.y + 1):
		out.append("%s %d" % [FALLBACK_WORD, n])
	out.append(FALLBACK_WORD)
	return out

## The name offline: one per session (the same until the game is closed), drawn with its own generator so a seeded
## match plays exactly as before
static func session_name() -> String:
	if is_generated(callsign):
		return callsign
	if _session == "":
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		_session = make(rng)
	return _session

## Passes the filter: no blocked pair, no blocked run of letters, no blocked number, ASCII letters, digits and spaces only
static func is_clean(text: String) -> bool:
	if text.length() > MAX_LENGTH or text.strip_edges() != text:
		return false
	var letters := ""
	var digits := ""
	for ch in text:
		var code := ch.unicode_at(0)
		if ch == " ":
			continue
		if code >= 48 and code <= 57:
			digits += ch
		elif (code >= 65 and code <= 90) or (code >= 97 and code <= 122):
			letters += ch.to_lower()
		else:
			return false # ASCII only: no look-alike letters
	for fragment in BLOCKED_FRAGMENTS:
		if letters.contains(fragment):
			return false
	for number in BLOCKED_NUMBERS:
		if digits.contains(number):
			return false
	var parts := text.split(" ")
	for pair: Array in BLOCKED_PAIRS:
		if parts.size() >= 2 and parts[0] == pair[0] and parts[1] == pair[1]:
			return false
	return true

## True for a name this file makes: two words from the lists, a number from 10 to 99, through the filter
static func is_generated(text: String) -> bool:
	var parts := text.split(" ")
	return parts.size() == 3 and ADJECTIVES.has(parts[0]) and NOUNS.has(parts[1]) and parts[2].length() == 2 and parts[2].is_valid_int() \
		and parts[2].to_int() >= 10 and is_clean(text)

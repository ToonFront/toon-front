class_name CommanderBank
extends Resource
# A bank of commander lines (CommanderLines describes a line). The starter bank, data/commander/bank.tres, holds
# what the core moments and the Test 3 clip need, at most CommanderLines.MAX_LINES lines; the 150-line bank, the
# recorded English lines and the real portraits wait for gate T3 (GAME_DESIGN 21).

const STARTER := "res://data/commander/bank.tres"

@export var lines: Array[Dictionary] = []

static var _starter: Array = []
static var _all: Array = []

## The starter bank's lines (loaded once)
static func starter_lines() -> Array:
	if _starter.is_empty():
		var bank := load(STARTER) as CommanderBank
		if bank:
			_starter = Array(bank.lines)
	return _starter

## The whole bank: the starter lines and the deed bank (DeedBank: deed lines, frames, the feud and more chatter; no
## rendered clips, so they play in gibberish until a voice is recorded for their ids)
static func all_lines() -> Array:
	if _all.is_empty():
		_all = starter_lines() + DeedBank.lines()
	return _all

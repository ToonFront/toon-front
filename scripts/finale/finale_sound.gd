class_name FinaleSound
extends RefCounted
# Lane finale (2026-11-28, item 7): the comic tag under the losers' excuse, the second edge of the result music (the
# victory or defeat sting is the first). Made in code by tools/make_finale_sounds.py (own work, no voice: D8; its
# PROVENANCE.csv row): four falling brass-like notes, the last one wobbling, well under the stings.

const OUTRO: AudioStream = preload("res://assets/audio/finale_outro.ogg")
## The reveal's stings, mastered loud by the same script (main's ruling 7): the game's victory and defeat stings
## through a soft clip, peak -1 dBFS, so the reveal is the loudest moment with the master under 0 dBFS
const STING_VICTORY: AudioStream = preload("res://assets/audio/finale_sting_victory.ogg")
const STING_DEFEAT: AudioStream = preload("res://assets/audio/finale_sting_defeat.ogg")

static func outro() -> AudioStream:
	return OUTRO

static func sting(won: bool) -> AudioStream:
	return STING_VICTORY if won else STING_DEFEAT

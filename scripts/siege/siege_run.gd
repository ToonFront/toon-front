class_name SiegeRun
extends Node
# The run of a Harbour Siege (GAME_DESIGN 9.3): 3 rounds; each round 3 waves and a boss wave; a 20 s break after every
# wave (the salvage shop, a free respec); after each round an extraction vote. Server or offline only: a client
# hears the phases from SiegeNet and shows them.
#
#   LANDING (LANDING_SECONDS) -> WAVE r.1 -> BREAK -> WAVE r.2 -> BREAK -> WAVE r.3 -> BREAK -> BOSS r -> VOTE -> ...
#   after round 3's boss wave the run is won: the crew rows home.
#
# A wave is lost when the crew holds no flag (a keg takes a flag: SiegeCarriers) or when the whole crew is down at
# once. A lost wave is played again once, after a break; lost twice, the run is lost.
#
# Extraction (9.3): 2 or more humans in the boat zone when a vote ends take the boat home with full pay. The rule
# for a room with one human (written down here, feature siege): that human alone in the boat zone extracts. The rule
# is "min(2, humans) humans in the zone": one human can never end the run for another, and a lone human is not
# held hostage by a rule written for a crew. A room with no human (a sim, a server warming up) never extracts.
# Pay: the crew's salvage. Extracted or won: full pay; a lost run: half (PAY_LOST). Nothing spends it yet (D2: the
# Workshop waits for the retention gate); it is the debrief's number.

signal phase_changed(phase: int, round_no: int, wave_no: int)
signal run_over(won: bool, extracted: bool)

enum Phase { LANDING, WAVE, BREAK, VOTE, OVER }

const LANDING_SECONDS := 10.0
const PAY_LOST := 0.5

var mode: HarbourSiegeMode = null
var phase: Phase = Phase.LANDING
var round_no: int = 1
## 1..3 a wave, 4 the boss wave
var wave_no: int = 0
var phase_time: float = 0.0
var phase_length: float = LANDING_SECONDS
## Waves lost so far, by "r.w"
var lost: Dictionary = {}
## Why each wave was lost: ["r.w", "flags" or "wiped", seconds into the wave] (the sims print it)
var lost_why: Array = []
var restarted: bool = false
var won: bool = false
var extracted: bool = false
var pay: int = 0
## [phase, round, wave, length, start] of every phase played (the sims read it)
var log_rows: Array = []

func _ready() -> void:
	_log()

func boss() -> bool:
	return wave_no == SiegeTuning.WAVES_PER_ROUND + 1

func in_wave() -> bool:
	return phase == Phase.WAVE

## Seconds left in the phase
func left() -> float:
	return maxf(0.0, phase_length - phase_time)

func _physics_process(delta: float) -> void:
	if mode == null or phase == Phase.OVER or mode.gm.is_game_over:
		return
	phase_time += delta
	if phase == Phase.WAVE and _wave_lost():
		lose_wave()
	elif phase_time >= phase_length:
		next_phase()

## Ends the phase now (its clock ran out, or a test skips it)
func next_phase() -> void:
	match phase:
		Phase.LANDING:
			_start_wave(1, 1)
		Phase.WAVE:
			_wave_won()
		Phase.BREAK:
			_start_wave(round_no, wave_no if restarted else wave_no + 1)
		Phase.VOTE:
			if _extracts():
				_end(true, true)
			else:
				_start_wave(round_no + 1, 1)

func _start_wave(r: int, w: int) -> void:
	round_no = r
	wave_no = w
	phase = Phase.WAVE
	phase_time = 0.0
	phase_length = SiegeTuning.BOSS_SECONDS if boss() else randf_range(SiegeTuning.WAVE_SECONDS.x, SiegeTuning.WAVE_SECONDS.y)
	if restarted:
		mode.restore_flags()
	restarted = false
	mode.wave_started()
	_log()

func _wave_won() -> void:
	mode.wave_cleared()
	if boss() and round_no == SiegeTuning.ROUNDS:
		_end(true, false)
		return
	_break(Phase.VOTE if boss() else Phase.BREAK)

func _break(kind: Phase) -> void:
	phase = kind
	phase_time = 0.0
	phase_length = SiegeTuning.BREAK_SECONDS
	mode.break_started()
	_log()

func _wave_lost() -> bool:
	return mode.flags_held() == 0 or mode.crew_wiped()

## The wave is lost: played again once after a break, else the run is lost
func lose_wave() -> void:
	var key := "%d.%d" % [round_no, wave_no]
	lost[key] = int(lost.get(key, 0)) + 1
	lost_why.append([key, "flags" if mode.flags_held() == 0 else "wiped", snappedf(phase_time, 0.1)])
	if lost[key] > SiegeTuning.RESTARTS_PER_WAVE:
		_end(false, false)
		return
	restarted = true
	mode.wave_lost()
	_break(Phase.BREAK)

func _extracts() -> bool:
	var humans := mode.humans()
	if humans.is_empty():
		return false
	var aboard := humans.filter(func(h: BaseCharacter) -> bool: return mode.in_boat_zone(h)).size()
	return aboard >= mini(2, humans.size())

func _end(crew_won: bool, by_extraction: bool) -> void:
	phase = Phase.OVER
	won = crew_won
	extracted = by_extraction
	pay = mode.salvage_earned if crew_won else floori(mode.salvage_earned * PAY_LOST)
	_log()
	run_over.emit(won, extracted)
	mode.gm.end_match(crew_won)

func _log() -> void:
	var start := mode.gm.match_time if mode else 0.0
	log_rows.append([phase, round_no, wave_no, phase_length, start])
	phase_changed.emit(phase, round_no, wave_no)

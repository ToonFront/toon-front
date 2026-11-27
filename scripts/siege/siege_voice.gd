class_name SiegeVoice
extends Node
# The waves on the radio (GAME_DESIGN 9.3; brief spec 7; design note 8). No new commander content: the enemy
# commander's existing plan lines, said by the existing CommanderVoice and shown on its radio card. At each wave's
# first carrier the enemy commander says plan_attack naming the keg's flag; at the boss wave's great keg, plan_regroup.
# The crew hears it as an intercepted enemy line (CommanderVoice.audience: no human on the enemy side). Offline and on
# the server only: the server's voice sends the line to each seat (packet 70), so a client fields no SiegeVoice.

const ATTACK := "plan_attack"
const REGROUP := "plan_regroup"

var mode: HarbourSiegeMode = null
## One row a call: [run phase index, moment, line id] (a check reads it)
var said: Array = []
var _called_in: int = -1 # the run's phase index (log_rows) of the last call: one call a wave, a replayed wave anew

func _ready() -> void:
	mode.director.fielded.connect(_on_fielded)

func _on_fielded(unit: BaseCharacter, _at: Vector3) -> void:
	var keg := SiegeKeg.of(unit)
	var wave_at: int = mode.run.log_rows.size()
	if keg == null or keg.target == null or wave_at == _called_in:
		return
	var voice := mode.gm.get_parent().get_node_or_null("CommanderVoice") as CommanderVoice
	if voice == null: # the voice is off (NetBoot option voice=off)
		return
	_called_in = wave_at
	var moment := REGROUP if keg.boss else ATTACK
	var def := MapRegistry.active().flag(StringName(keg.target.point_id))
	var facts := {"flag": def.name if def else keg.target.point_name, "flag_letter": def.short_name if def else keg.target.short_name,
		"order": "regroup" if keg.boss else "attack"}
	var line := voice.speak(BaseCharacter.Team.RED, moment, facts, true) # forced: a wave's call is news, not chatter
	said.append([wave_at, moment, line.get("id", "")])

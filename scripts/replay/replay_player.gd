class_name ReplayPlayer
extends Node3D
# Plays a ReplayRecording back in the world it is added to: one puppet per recorded unit (the real Trooper scene,
# driven by UnitState.apply), positions and angles interpolated between the samples, and every event fired again
# when its time comes: the shot through the puppet's own weapon (flash, report, tracer, impact), the hurt sound,
# the fall, the kill feed, the flags and the tickets. Any speed, slow motion included (Engine.time_scale slows the
# effects with it).
#
# Where the events go:
#   always          the puppets themselves, and the `event_fired` signal (overlays listen to it)
#   game_manager    when set, kills and tickets go out through its signals, so a HUD bound to it shows them.
#                   Never set it to a live match's manager: the kills would count.
#   drive_flags     when true, the map's flags show the recorded owner and progress (their own rules stop)

signal event_fired(event: Array)
signal finished()

const PUPPET_SCENE := preload("res://scenes/characters/base_character.tscn")
const PARKED := Vector3(0.0, -200.0, 0.0) # where an unused puppet waits, under the map

var recording: ReplayRecording = null
var time: float = 0.0
var end_time: float = 0.0
var speed: float = 1.0
var playing: bool = false
## Units to show (ids); empty = every unit. Shots from the others at a shown unit still draw their tracer.
var only_ids: Array = []
var game_manager: GameManager = null
var drive_flags: bool = false
## id -> BaseCharacter
var puppets: Dictionary = {}
## Puppets made earlier that this player may dress and use (the killcam keeps two ready, so a death never waits
## for a model to load)
var spare: Array = []

var _alive: Dictionary = {} # id -> bool, from the kill and respawn events as they fire
var _next_event: int = 0
var _flags: Array[CapturePoint] = []

## Makes a hidden puppet for `team` (to hand to a player's `spare`)
static func make_puppet(parent: Node, team: int, unit_name: String = "") -> BaseCharacter:
	var p := PUPPET_SCENE.instantiate() as BaseCharacter
	p.team = team as BaseCharacter.Team
	p.character_name = unit_name
	p.name = "Puppet%s" % ("Blue" if team == BaseCharacter.Team.BLUE else "Red")
	parent.add_child(p)
	UnitState.make_puppet(p)
	# nothing touches a puppet: no bullet, bot sight line, capture zone or body
	p.collision_layer = 0
	for hit_box in p.hit_boxes.get_children():
		(hit_box as Area3D).collision_layer = 0
	park(p)
	return p

static func park(p: BaseCharacter) -> void:
	p.visible = false
	p.global_position = PARKED
	p.velocity = Vector3.ZERO
	p.process_mode = Node.PROCESS_MODE_DISABLED

## Hides the live match's units and mutes their gunfire while a replay plays over it. Returns what to give back to
## show_live().
static func hide_live(units: Array) -> Array:
	var hidden: Array = []
	for unit: BaseCharacter in units:
		var fx: Array = []
		for weapon in unit.weapons:
			var weapon_fx := weapon.get_node_or_null("WeaponFX")
			if weapon_fx and weapon_fx.get("enabled") == true:
				weapon_fx.set("enabled", false)
				fx.append(weapon_fx)
		hidden.append([unit, unit.visible, fx])
		unit.visible = false
	return hidden

static func show_live(hidden: Array) -> void:
	for entry: Array in hidden:
		if is_instance_valid(entry[0]):
			(entry[0] as Node3D).visible = entry[1]
		for weapon_fx: Node in entry[2]:
			if is_instance_valid(weapon_fx):
				weapon_fx.set("enabled", true)

## Starts playing `rec` from `from` to `to` (match seconds)
func play(rec: ReplayRecording, from: float, to: float) -> void:
	recording = rec
	time = maxf(from, rec.start_time())
	end_time = minf(to, rec.end_time())
	_next_event = rec.first_event_after(time)
	_flags.clear()
	if drive_flags:
		_flags = ReplayWorld.flags(get_tree())
		for f in _flags:
			f.set_process(false)
	var at := rec.state_at(time)
	_alive.clear()
	for id: int in at["units"]:
		if only_ids.is_empty() or only_ids.has(id):
			_alive[id] = at["units"][id]["alive"]
			_puppet_for(id)
	_apply(at)
	playing = true

func stop() -> void:
	playing = false
	for id: int in puppets:
		park(puppets[id])
		spare.append(puppets[id])
	puppets.clear()

func puppet(id: int) -> BaseCharacter:
	return puppets.get(id) as BaseCharacter

func _puppet_for(id: int) -> BaseCharacter:
	if puppets.has(id):
		return puppets[id]
	var team := recording.unit_team(id)
	var p: BaseCharacter = null
	for s: BaseCharacter in spare:
		if int(s.team) == team:
			p = s
			break
	if p:
		spare.erase(p)
	else:
		p = make_puppet(self, team)
	p.character_name = recording.unit_name(id)
	p.set_meta(UnitState.META_ID, id)
	p.process_mode = Node.PROCESS_MODE_INHERIT
	p.visible = true
	puppets[id] = p
	return p

func _process(delta: float) -> void:
	if not playing:
		return
	advance(delta * speed)

## Moves the replay on by `seconds` of match time: fires the events on the way, then poses the puppets
func advance(seconds: float) -> void:
	time = minf(time + seconds, end_time)
	while _next_event < recording.events.size() and float(recording.events[_next_event][0]) <= time + 0.0001:
		_fire(recording.events[_next_event])
		_next_event += 1
	_apply(recording.state_at(time))
	if time >= end_time:
		playing = false
		finished.emit()

func _apply(at: Dictionary) -> void:
	for id: int in puppets:
		var p: BaseCharacter = puppets[id]
		var s: Dictionary = at["units"].get(id, {})
		if s.is_empty():
			p.visible = false
			continue
		p.visible = true
		var alive: bool = _alive.get(id, s["alive"])
		if alive != s["alive"] and at["next"].has(id):
			s = at["next"][id] # the kill or respawn already happened: the later sample is the truth
		if alive != s["alive"]:
			s = s.duplicate()
			s["alive"] = alive
		UnitState.apply(p, s)
	if drive_flags:
		for k in mini(_flags.size(), (at["flags"] as Array).size()):
			var f := _flags[k]
			var fs: Array = at["flags"][k]
			if f.current_owner != fs[0] or absf(f.capture_progress - fs[1]) > 0.001 or f.is_contested != fs[2]:
				f.current_owner = fs[0] as CapturePoint.OwnerTeam
				f.capture_progress = fs[1]
				f.is_contested = fs[2]
				f.update_visuals()
				f.state_changed.emit()

func _fire(e: Array) -> void:
	match int(e[1]):
		ReplayRecording.Kind.SHOT:
			_fire_shot(e)
		ReplayRecording.Kind.DAMAGE:
			var victim := puppet(e[2])
			if victim and not victim.health_component.is_dead:
				victim.health_component.damage_taken.emit(e[4], e[5], puppet(e[3]))
		ReplayRecording.Kind.KILL:
			_alive[int(e[2])] = false
			var victim := puppet(e[2])
			if victim:
				UnitState.apply(victim, {"alive": false, "killer": puppet(e[3])})
				if game_manager:
					game_manager.unit_killed.emit(victim, puppet(e[3]), e[4])
		ReplayRecording.Kind.RESPAWN:
			_alive[int(e[2])] = true
		ReplayRecording.Kind.SPAWN:
			if only_ids.is_empty() or only_ids.has(int(e[2])):
				_alive[int(e[2])] = true
				_puppet_for(e[2])
		ReplayRecording.Kind.LEAVE:
			var gone := puppet(e[2])
			if gone:
				gone.visible = false
		ReplayRecording.Kind.FLAG:
			if drive_flags and int(e[2]) < _flags.size():
				var f := _flags[int(e[2])]
				f.current_owner = int(e[3]) as CapturePoint.OwnerTeam
				f.ownership_changed.emit(int(e[3]) as CapturePoint.OwnerTeam, int(e[4]) as CapturePoint.OwnerTeam)
		ReplayRecording.Kind.TICKETS:
			if game_manager:
				game_manager.blue_tickets = e[2]
				game_manager.red_tickets = e[3]
				game_manager.tickets_updated.emit(e[2], e[3])
	event_fired.emit(e)

# The shooter's own weapon fires its effects (flash, report, tracer, impact) along the recorded path. A shooter
# that is not shown still draws its tracer when it hits a shown unit.
func _fire_shot(e: Array) -> void:
	var shooter := puppet(e[2])
	var surface := int(e[6]) as WeaponBase.Surface
	if shooter and not shooter.health_component.is_dead:
		var index := int(e[10])
		if index != shooter.current_weapon_index and index < shooter.weapons.size():
			UnitState.apply(shooter, {"weapon": index})
		shooter.current_weapon.shot_resolved.emit(e[3], e[4], e[5], surface, e[7])
	elif puppet(e[8]) != null:
		var pool := CombatFX.for_tree(get_tree())
		pool.tracer(e[3], e[4], Color(1.0, 0.9, 0.6), e[7])
		pool.impact(e[4], e[5], surface, e[7])

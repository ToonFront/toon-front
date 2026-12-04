class_name HealthComponent
extends Node

signal health_changed(current_hp: float, max_hp: float)
signal damage_taken(amount: float, is_headshot: bool, attacker: Node)
signal died(killer: Node)

@export var max_hp: float = 100.0
var current_hp: float = 100.0
var is_dead: bool = false
## Every hit is scaled by this (lane tools t2: 0.75 for a mate in a stew pot's ring; scripts/roles/stew_pot.gd sets and clears it)
var take_scale: float = 1.0
var owner_character: Node = null
# Where the latest hit landed (Vector3.INF when the damage has no point, e.g. a burn tick). It is set just before
# damage_taken fires, so a damage_taken handler reads it synchronously; the signal's own arguments stay unchanged.
var last_hit_position: Vector3 = Vector3.INF
## Whether the latest hit was a headshot (read by the kill feed when that hit was the last one)
var last_hit_headshot: bool = false

func _ready() -> void:
	current_hp = max_hp
	owner_character = get_parent()

func take_damage(amount: float, is_headshot: bool, attacker: Node = null, hit_position: Vector3 = Vector3.INF) -> void:
	amount = load("res://scripts/roles/kit/big_moment.gd").guard_damage(owner_character, attacker, amount) # lane moments (R-7): the Boarding Party's guard; by path: naming BigMoment here closes a load cycle
	amount = load("res://scripts/roles/spot_board.gd").mark_damage(owner_character, attacker, amount, is_headshot) # lane deadeye, contract 4 and 6: the Spyglass Mark's 1.15x; by path, the class name closes a load cycle (R-7)
	# A zero or negative amount must never heal (or announce a hit)
	if is_dead or amount <= 0.0:
		return
	
	amount *= take_scale
	last_hit_position = hit_position
	last_hit_headshot = is_headshot
	current_hp = max(0.0, current_hp - amount)
	damage_taken.emit(amount, is_headshot, attacker)
	health_changed.emit(current_hp, max_hp)
	
	if current_hp <= 0.0:
		is_dead = true
		died.emit(attacker)

func heal(amount: float) -> void:
	if is_dead or amount <= 0.0:
		return
	current_hp = min(max_hp, current_hp + amount)
	health_changed.emit(current_hp, max_hp)

func reset() -> void:
	is_dead = false
	current_hp = max_hp
	health_changed.emit(current_hp, max_hp)

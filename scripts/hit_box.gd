class_name HitBox
extends Area3D

@export var is_headshot: bool = false
@export var health_component: HealthComponent
@export var character: Node

func _ready() -> void:
	# Ensure hitbox is in the Hitbox layer (Layer 4)
	collision_layer = 8 # 1 << 3
	collision_mask = 0

func receive_damage(amount: float, attacker: Node = null, hit_position: Vector3 = Vector3.INF) -> void:
	if health_component:
		health_component.take_damage(amount, is_headshot, attacker, hit_position)

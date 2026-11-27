class_name FloatingDamageLabel
extends Label3D
# A damage number that floats 1 m up and fades out over 0.6 s: white for a body hit, gold with "!" for a headshot.

const RISE_M: float = 1.0
const LIFETIME_S: float = 0.6
const NORMAL_COLOR := Color(1.0, 1.0, 1.0)
const HEADSHOT_COLOR := Color(1.0, 0.8, 0.1)
const NORMAL_FONT_SIZE: int = 46
const HEADSHOT_FONT_SIZE: int = 66

# The label lives in the root, not on the victim, so it stays where the hit landed while the unit moves on
static func spawn(tree: SceneTree, world_pos: Vector3, amount: float, is_headshot: bool) -> FloatingDamageLabel:
	var label := FloatingDamageLabel.new()
	tree.root.add_child(label)
	label.global_position = world_pos
	label.show_damage(amount, is_headshot)
	return label

func show_damage(amount: float, is_headshot: bool) -> void:
	var shown := maxi(1, roundi(amount))
	text = ("%d!" if is_headshot else "%d") % shown
	modulate = HEADSHOT_COLOR if is_headshot else NORMAL_COLOR
	font_size = HEADSHOT_FONT_SIZE if is_headshot else NORMAL_FONT_SIZE
	outline_size = 10
	outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	# Always faces the camera, same size on screen at any range, readable through walls and smoke
	billboard = BaseMaterial3D.BILLBOARD_ENABLED
	fixed_size = true
	pixel_size = 0.0009
	no_depth_test = true
	shaded = false
	render_priority = 10
	outline_render_priority = 9

	var tween := create_tween().set_parallel(true)
	tween.tween_property(self, "position:y", position.y + RISE_M, LIFETIME_S).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "modulate:a", 0.0, LIFETIME_S).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(self, "outline_modulate:a", 0.0, LIFETIME_S).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.chain().tween_callback(queue_free)

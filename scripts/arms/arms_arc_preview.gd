class_name ArmsArcPreview
extends MeshInstance3D
# The keg mortar's arc, shown while aiming (GAME_DESIGN 5, D20 weapon table). Arms.equip puts one on a weapon whose
# stats are lobbed. While its holder is the local Player, alive, with this weapon out, it draws the arc the keg would fly
# from the crosshair's aim this frame (ArmsKeg.plan, the same call launch() makes) and a ring where it would burst.
# Choice: shown whenever the mortar is out, not only with the aim button held: a lob is always aimed by its arc.

const POINTS := 24
const RING_SEGMENTS := 20
const LINE_COLOR := Color("e6dcc6") # kit.PALETTE "bone"
const RING_COLOR := Color("c9973a") # kit.PALETTE "brass"

var end_point := Vector3.ZERO ## where the shown arc bursts (suites read it)
var _mesh := ImmediateMesh.new()

func _ready() -> void:
	name = "ArcPreview"
	top_level = true
	mesh = _mesh
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	material_override = mat
	visible = false

func _process(_delta: float) -> void:
	var weapon := get_parent() as WeaponBase
	if weapon == null or weapon.stats == null or not weapon.stats.lobbed:
		queue_free() # the weapon became another weapon
		return
	var holder := weapon.get_parent()
	while holder and not holder is BaseCharacter:
		holder = holder.get_parent()
	var player := holder as Player
	var shown := player != null and player.current_weapon == weapon and not player.health_component.is_dead and player.is_inside_tree()
	visible = shown
	if not shown:
		return
	var ray := player.camera_pivot.aim_ray(player.global_position + Vector3(0.0, player.aim_height, 0.0))
	var planned := ArmsKeg.plan(weapon, ray[1])
	var from := ArmsKeg.muzzle_of(weapon)
	end_point = planned[0]
	global_transform = Transform3D.IDENTITY
	_mesh.clear_surfaces()
	_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	_mesh.surface_set_color(LINE_COLOR)
	for i in POINTS + 1:
		_mesh.surface_add_vertex(ArmsKeg.arc_point(from, end_point, planned[1], planned[1] * i / POINTS))
	_mesh.surface_end()
	_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	_mesh.surface_set_color(RING_COLOR)
	var radius: float = weapon.stats.blast_radius
	for i in RING_SEGMENTS + 1:
		var a := TAU * i / RING_SEGMENTS
		_mesh.surface_add_vertex(end_point + Vector3(cos(a) * radius, 0.05, sin(a) * radius))
	_mesh.surface_end()

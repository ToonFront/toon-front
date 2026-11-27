class_name RoleLook
extends RefCounted
# The body a role wears (feature install, 2026-11-24). A skin may name a showpiece body per role (CharacterSkin.role_bodies:
# the boarder of each faction). That body is rigged on the faction's own skeleton, so the unit keeps its skeleton,
# AnimationPlayer, WeaponHold, hit boxes and scale: only the skinned mesh and its Skin change. Every other role wears
# the faction body, which is remembered the first time a body is swapped.
# One owner: this class is the only writer of the body mesh after spawn. RoleState.set_role calls it (one line), and
# every peer passes there (a client through RoleNet.on_event -> Roles.assign), so no packet carries the body. A death,
# the topple and a respawn leave the mesh alone; a respawn that changes the role comes back here through set_role.
# A skin without role_bodies (the robot fallback) is never touched.

const META_FACTION := &"role_look_faction"
## The look CharacterVisual._dress gives the faction body (the rim; the rest comes from the skin)
const RIM: float = 0.6

## path -> [Mesh, Skin] of a role body, loaded once
static var _bodies := {}

## Puts the body of `role_id` on `unit` (the faction body when the skin names none for that role)
static func wear(unit: BaseCharacter, role_id: StringName) -> void:
	var visual := unit.get_node_or_null("CharacterModel") as CharacterVisual
	if visual == null or visual.skin == null or visual.model == null:
		return
	var bodies: Dictionary = visual.skin.role_bodies
	var mi := body_of(visual)
	if mi == null or (bodies.is_empty() and not mi.has_meta(META_FACTION)):
		return
	if not mi.has_meta(META_FACTION):
		mi.set_meta(META_FACTION, [mi.mesh, mi.skin])
	var want: Array = mi.get_meta(META_FACTION)
	var path: String = bodies.get(role_id, "")
	if path != "":
		var own := _load(path)
		if not own.is_empty():
			want = own
	if mi.mesh == want[0]:
		return
	mi.mesh = want[0]
	mi.skin = want[1]
	# set_mesh keeps the old surface override (the faction texture): clear it, then make the toon material from the
	# new mesh's own material, as CharacterVisual._dress does. The team outline (material_overlay) stays.
	var look := {"rim": RIM, "boost": visual.skin.albedo_boost, "gamma": visual.skin.albedo_gamma, "fill": visual.skin.shade_fill}
	for surface in mi.mesh.get_surface_count():
		mi.set_surface_override_material(surface, null)
		var source := mi.mesh.surface_get_material(surface) as BaseMaterial3D
		if source:
			mi.set_surface_override_material(surface, ToonKit.from_material(source, look))

## The unit's skinned body (a role prop has no skin)
static func body_of(visual: CharacterVisual) -> MeshInstance3D:
	for node in visual.model.find_children("*", "MeshInstance3D", true, false):
		if (node as MeshInstance3D).skin != null:
			return node
	return null

static func _load(path: String) -> Array:
	if not _bodies.has(path):
		_bodies[path] = []
		if ResourceLoader.exists(path):
			var scene := (load(path) as PackedScene).instantiate()
			for node in scene.find_children("*", "MeshInstance3D", true, false):
				if (node as MeshInstance3D).skin != null:
					_bodies[path] = [(node as MeshInstance3D).mesh, (node as MeshInstance3D).skin]
					break
			scene.free()
	return _bodies[path]

extends RefCounted
# Headless runs only: stops the engine error spam
#   ERROR: Parameter "m" is null.  at: mesh_get_surface_count (servers/rendering/dummy/storage/mesh_storage.h:120)
# (lane moments, agent 10, 2026-12-03; ~240 lines in every sim match log, one per freed MeshInstance3D).
# Cause (Godot 4.3 dummy renderer, proven by tools in .runs/mnull of lane moments): when a MeshInstance3D is freed and
# it held the LAST reference to its mesh, the mesh RID is freed first; the dummy mesh storage tells no instance about
# it, so freeing the render instance then reads a freed mesh. Keeping the mesh alive one frame past the node's removal
# frees the instance first. Real renderers (desktop, web) track the dependency and never print it: nothing to do there.
# Measures nothing and changes no game state: it only holds a reference for one frame.

static var _held: Array[Mesh] = []

static func install(tree: SceneTree) -> void:
	if DisplayServer.get_name() != "headless":
		return
	tree.node_removed.connect(_on_removed)
	tree.process_frame.connect(_held.clear)

static func _on_removed(node: Node) -> void:
	var mi := node as MeshInstance3D
	if mi and mi.mesh:
		_held.append(mi.mesh)

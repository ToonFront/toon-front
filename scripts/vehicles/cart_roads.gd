class_name CartRoads
extends Node
# The cart's own navmesh (M13). The walkers' navmesh keeps 0.75 m off the props, and its paths run through gaps a
# 4.6 m cart cannot turn in: at Cove a cart bound for C wedged between the west district's sacks and crate and its bots
# boarded, wedged and gave up again for the rest of the match (cart suite "bots", sim_match's stuck bots). The same
# source geometry baked for a cart-sized agent keeps the cart's roads that far off every prop.
# Baked once a map per process (a map's static colliders are the same every match: kit pieces from data), on the first
# drive of the match, on the end that drives bots (offline or the server). A child of the depot: it frees its RIDs.

## Clearance of a cart's road from the props. The body is 1.36 m wide; at the tightest turn (4.5 m) its 4.6 m length
## sweeps a band 1.85 m wide, and pure pursuit cuts a bend's inside by up to about half a metre more: 1.5 m a side.
const CART_RADIUS: float = 1.5

static var _baked: Dictionary = {} # map id -> NavigationMesh baked for the cart

var _map: RID
var _region: RID

static func of(depot: Node) -> CartRoads:
	var roads := depot.get_node_or_null("CartRoads") as CartRoads
	if roads == null:
		roads = CartRoads.new()
		roads.name = "CartRoads"
		depot.add_child(roads)
	return roads

## The cart's road from one point to another (empty when the map has no navmesh)
func path(from: Vector3, to: Vector3) -> PackedVector3Array:
	if not _map.is_valid():
		_build()
	if not _map.is_valid():
		return PackedVector3Array()
	return NavigationServer3D.map_get_path(_map, from, to, true)

func _build() -> void:
	var walkers := get_parent().get_parent().get_node_or_null("Map/NavigationRegion3D") as NavigationRegion3D
	if walkers == null or walkers.navigation_mesh == null:
		return
	var def := MapRegistry.active()
	var key: StringName = def.id if def else &""
	var mesh: NavigationMesh = _baked.get(key)
	if mesh == null:
		mesh = walkers.navigation_mesh.duplicate() as NavigationMesh
		mesh.agent_radius = CART_RADIUS
		var source := NavigationMeshSourceGeometryData3D.new()
		NavigationServer3D.parse_source_geometry_data(mesh, source, walkers)
		NavigationServer3D.bake_from_source_geometry_data(mesh, source)
		_baked[key] = mesh
	_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(_map, mesh.cell_size)
	NavigationServer3D.map_set_cell_height(_map, mesh.cell_height)
	# The world's map takes navigation/3d/merge_rasterizer_cell_scale (0.001) from the project; a map made here starts
	# at 1.0, its 0.25 m merge cell joins Recast's close vertices and every match logged "Attempted to merge a
	# navigation mesh polygon edge with another already-merged edge" (commander_b's console check).
	NavigationServer3D.map_set_merge_rasterizer_cell_scale(_map, NavigationServer3D.map_get_merge_rasterizer_cell_scale(walkers.get_navigation_map()))
	NavigationServer3D.map_set_active(_map, true)
	_region = NavigationServer3D.region_create()
	NavigationServer3D.region_set_map(_region, _map)
	NavigationServer3D.region_set_transform(_region, walkers.global_transform)
	NavigationServer3D.region_set_navigation_mesh(_region, mesh)
	NavigationServer3D.map_force_update(_map)

func _exit_tree() -> void:
	if _region.is_valid():
		NavigationServer3D.free_rid(_region)
	if _map.is_valid():
		NavigationServer3D.free_rid(_map)
	_region = RID()
	_map = RID()

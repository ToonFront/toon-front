class_name ClipStage
extends Node3D
# The link page's stage (lane shareclip, 2026-11-27; main's ruling 6): only what the shared moment needs, not a match.
# The map (its terrain, props, light and sea), a replay player over it (MatchReplay + ReplayPlayer puppets, the replay
# camera) and ShareClip in view mode. No GameManager in the tree, no bots, no HUD, no door, no network: Main's _ready
# (bots, HUD, the arc, the commanders, roles, carts, ...) is what made the page wait about 11 s after the card.
# clip_view.gd fetches the packs the map needs, then changes to this scene with ShareClip.link set.

const SCENE := "res://scripts/shareclip/clip_stage.tscn" # tools/web/packs.json lists it in boot_roots (only scripts)
const NO_BAKE_GROUP := &"shareclip_no_nav" # the replay drives puppets by the recording: no navigation mesh is needed

var map: MapRoot = null
var replay: MatchReplay = null
var share: ShareClip = null

func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	map = MatchModes.load_map()
	map.name = "Map"
	_skip_nav_bake(map)
	add_child(map)
	var t1 := Time.get_ticks_msec()
	var fx := CombatFX.new()
	fx.name = "CombatFX"
	add_child(fx)
	var gm := GameManager.new() # never enters the tree: MatchReplay reads its (empty) scores and its signal only
	var screen := Control.new() # stands in for the results screen MatchReplay hides and shows
	screen.name = "NoResults"
	screen.visible = false
	add_child(screen)
	var recorder := ReplayRecorder.new() # never enters the tree either: MatchReplay only asks that there is one
	replay = MatchReplay.attach(self, gm, recorder, screen)
	share = ShareClip.new()
	share.name = "ShareClip"
	share.screen = screen
	share.gm = gm
	share.replay = replay
	add_child(share)
	tree_exited.connect(func() -> void:
		gm.free()
		recorder.free())
	ShareClip.note("[shareclip] stage ready map_ms=%d total_ms=%d at_ms=%d" % [t1 - t0, Time.get_ticks_msec() - t0, Time.get_ticks_msec()])

## The map's _ready bakes a navigation mesh from every collider (seconds in the browser): the stage points it at a
## group no node is in, so the bake parses nothing. A siege map sets its own groups and still bakes (rare in a link).
static func _skip_nav_bake(m: MapRoot) -> void:
	var region := m.get_node_or_null("NavigationRegion3D") as NavigationRegion3D
	if region == null or region.navigation_mesh == null:
		return
	var mesh := region.navigation_mesh.duplicate() as NavigationMesh
	mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
	mesh.geometry_source_group_name = NO_BAKE_GROUP
	region.navigation_mesh = mesh

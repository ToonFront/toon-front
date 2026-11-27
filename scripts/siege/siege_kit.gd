class_name SiegeKit
extends RefCounted
# Harbour Siege's looks in one place: the model paths and node names of the carriers' kegs, the boat and the shop
# board (built by tools/world_kit/siege_kit.py from kit parts, kit.PALETTE only). A hero longboat may replace the kit
# boat later: change BOAT_MODEL here and nothing else (its node names are the BOAT_* constants below).
# Where a model is not built yet, a plain stand-in from the existing kit takes its place.

const KEG_MODEL := "res://assets/siege/carrier_keg.glb"
const GREAT_KEG_MODEL := "res://assets/siege/great_keg.glb"
const BOAT_MODEL := "res://assets/siege/longboat.glb"
const SHOP_MODEL := "res://assets/siege/shop_board.glb"
## Node names inside the boat model the game looks up (a hero longboat must keep them)
const BOAT_ROOT := &"SiegeBoat"
const BOAT_ZONE_MARK := &"BoatZone"
const SHOP_ROOT := &"SiegeShop"
const GREAT_KEG_SCALE := 1.6
## The shop board's spot from the boat zone's centre; it faces the centre
const SHOP_AT := Vector3(-5.0, 0.0, -1.5)

static func _load(path: String) -> Node3D:
	if not ResourceLoader.exists(path):
		return null
	var model := (load(path) as PackedScene).instantiate() as Node3D
	ToonKit.restyle(model)
	return model

## The keg a carrier holds (the boss: the great keg)
static func keg(great: bool) -> Node3D:
	var model := _load(GREAT_KEG_MODEL if great else KEG_MODEL)
	if model == null:
		model = KegMine.model()
		if great:
			model.scale = Vector3.ONE * GREAT_KEG_SCALE
	return model

## The longboat, named BOAT_ROOT, placed so its BOAT_ZONE_MARK empty lies on `zone` (null while it is not built)
static func boat(zone: Vector3) -> Node3D:
	var model := _load(BOAT_MODEL)
	if model == null:
		return null
	model.name = BOAT_ROOT
	var mark := model.find_child(String(BOAT_ZONE_MARK), true, false) as Node3D
	model.position = zone - (mark.position if mark else Vector3.ZERO)
	return model

## The shop board beside the boat zone, named SHOP_ROOT, its face toward the zone's centre (null while not built)
static func shop_board(zone: Vector3) -> Node3D:
	var model := _load(SHOP_MODEL)
	if model == null:
		return null
	model.name = SHOP_ROOT
	model.position = zone + SHOP_AT
	model.rotation.y = atan2(SHOP_AT.x, SHOP_AT.z) # its -Z face toward the centre
	return model

## The boat and the shop board at the boat zone, under `parent` (HarbourSiegeMode.setup, every peer)
static func dress(parent: Node, zone: Vector3) -> void:
	for model: Node3D in [boat(zone), shop_board(zone)]:
		if model:
			parent.add_child(model)

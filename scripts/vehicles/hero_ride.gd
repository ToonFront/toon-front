class_name HeroRide
extends RefCounted
# The hero ride art (feature rides, 2026-11-23): each team's mule cart wears its faction's hero parts, blue the marine's
# and red the smuggler's (assets/vehicles/hero/, made by tools/character_pipeline/hero_vehicles.py: TRELLIS.2 plan B
# -> fit_vehicle.py, in the kit's own frame, so each part drops in where its stand-in stands).
#
# Visual only. The body, the ground contacts, the seats and the tuning are MuleCart's and stay as they are: the hero
# parts are children of the cart's Look, swung and spun by the same code as the stand-ins. A part whose file is missing
# keeps its kit stand-in (tools/world_kit/vehicles.py); the mule goes as a whole (a hero body on stand-in legs would not
# meet them). The seats: fit_vehicle.py fitted each hero cart's bed to the stand-in's seats, so its Seat0-2 markers are
# MuleCart.SEAT_OFFSETS to the millimetre (suite rides checks they stay so).

const DIR := "res://assets/vehicles/hero/"
## By BaseCharacter.Team: blue wears the marine's ride, red the smuggler's
const FACTIONS: Array[String] = ["marine", "smuggler"]
## The hero mule is one file: its body and four legs as mesh nodes on one material (one texture set a mule), each leg's
## origin at its pivot, the top cut 0.55 m up, so a leg swings by its own rotation.x and its foot is at 0
const MULE_LEG := "%s_mule_leg%d"
## The hitch: the mule's rear clears the cart's front by this much. The hero mules run 28-40 % longer than the stand-in
## and were centred on its length (fit_mule_part.py, "the hitch end is the install lane's to move"), so their rumps
## reach to the cart's shaft stub (marine 2 cm short of it, smuggler 11 cm into it). 8 cm: a clear gap at 28 px a metre
## that still reads as harnessed; the check's bar is 5 cm.
const HITCH_GAP: float = 0.08
## The mule's size (2026-11-23): its head stays inside the cart's body capsule, so a round that hits the head hits
## the cart. The look is scaled down about its feet until the nose is at or behind the capsule's front end, but not under
## MIN_HEIGHT of the stand-in's height (2.32 m: the kit's mule_body.glb top; suite rides measures it); a mule held at
## that floor sticks out, and MuleCart's front dismount spot clears its head by HEAD_CLEAR instead.
const STAND_IN_TOP: float = 2.32
const MIN_HEIGHT: float = 0.8
const HEAD_CLEAR: float = 0.3

## Where the parts are looked for (a test points it at an empty folder to see the stand-ins)
static var dir: String = DIR

static func faction(team: int) -> String:
	return FACTIONS[clampi(team, 0, FACTIONS.size() - 1)]

## The file of a team's hero part ("cart", "wheel", "mule"), or "" when it is missing
static func path(team: int, part: String) -> String:
	var file := dir + faction(team) + "_" + part + ".glb"
	return file if ResourceLoader.exists(file) else ""

## The team's hero mule, instanced, when its file is there and holds its four legs; else null (the cart keeps the stand-ins).
## Only with the hero cart: the hitch is fitted to the hero cart's front, and the stand-in cart's shafts run along the
## stand-in mule (to z -2.36), so a hero mule hitched to them would stand 1.5 m out.
static func mule(team: int) -> Node3D:
	var file := path(team, "mule")
	var scene: PackedScene = load(file) as PackedScene if file != "" and path(team, "cart") != "" else null
	var out: Node3D = scene.instantiate() as Node3D if scene else null
	if out and legs(out, team).size() < 4:
		out.free()
		out = null
	return out

## The four legs of an instanced hero mule, in MuleCart.LEG_HIPS's order (hind left, hind right, fore left, fore right),
## so the diagonal pairs swing together as the stand-in's do; empty when a leg node is missing
static func legs(mule: Node, team: int) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for i in 4:
		var leg := mule.find_child(MULE_LEG % [faction(team), i], true, false) as Node3D
		if leg == null:
			return []
		out.append(leg)
	return out

## Fits the mule to the cart: a hero mule's look (`hero`, under `mule`) is scaled down about its feet so that, hitched,
## its nose stays at or behind nose_z() (not under MIN_HEIGHT of the stand-in); then the mule is moved forward to the hitch
## (the stand-ins, `hero` null, stay where the kit put them)
static func hitch(look: Node3D, mule: Node3D, hero: Node3D) -> void:
	if hero == null:
		return
	var front := cart_front(look, mule)
	var box := box_in(hero, look)
	var fit := (front - HITCH_GAP - nose_z()) / maxf(0.01, box.size.z)
	hero.scale = Vector3.ONE * clampf(fit, MIN_HEIGHT * STAND_IN_TOP / maxf(0.01, box.end.y), 1.0)
	mule.position.z = hitch_z(look, mule)

## The front end of the cart's body capsule (z -2.9): a hero mule's nose stays at or behind it
static func nose_z() -> float:
	return MuleCart.BODY_CENTER.z - MuleCart.BODY_LENGTH * 0.5

## The front (least z) of the cart's own parts under its Look: everything but the mule
static func cart_front(look: Node3D, mule: Node3D) -> float:
	var front := INF
	for part in look.get_children():
		if part != mule and part is Node3D:
			front = minf(front, box_in(part, look).position.z)
	return front

## How far the mule moves forward (along -z, in the cart's frame) so its box clears the box of the cart's other parts
## (the cart and its wheels) by HITCH_GAP: 0 when it already does
static func hitch_z(look: Node3D, mule: Node3D) -> float:
	var front := cart_front(look, mule)
	var rear := box_in(mule, look).end.z
	return minf(0.0, front - HITCH_GAP - rear) if front < INF else 0.0

## The box round every mesh under `node`, in the frame of `frame` (an ancestor), from the meshes' own boxes
static func box_in(node: Node3D, frame: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var nodes: Array = node.find_children("*", "MeshInstance3D", true, false)
	nodes.append(node)
	for n in nodes:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var box := relative(mi, frame) * mi.mesh.get_aabb()
		out = box if first else out.merge(box)
		first = false
	return out

## A node's transform in the frame of an ancestor (works before either is in the tree)
static func relative(node: Node3D, frame: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != frame:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf

## The hero parts a cart wears, by faction: {"marine": n, "smuggler": n} over the scenes under its Look (4 a full cart:
## the cart, 2 wheels and the mule)
static func worn(cart: Node) -> Dictionary:
	var out := {}
	for f in FACTIONS:
		out[f] = 0
	var look := cart.get_node_or_null("Look")
	if look == null:
		return out
	for n in look.find_children("*", "", true, false):
		var file: String = n.scene_file_path
		if file.begins_with(dir) and file.get_file().get_slice("_", 0) in FACTIONS:
			out[file.get_file().get_slice("_", 0)] += 1
	return out

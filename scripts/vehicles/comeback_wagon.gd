class_name ComebackWagon
extends MuleCart
# The comeback wagon (D22, part of M15 pulled before gate POP; feature escort): an armoured flagship wagon with 4 seats, a
# driver and 3 gunners, that the team behind earns once a Conquest match (Comeback, scripts/vehicles/comeback.gd).
#
# It is the mule cart in all that moves: the same `drive`, the same body and contacts, so the same prediction and
# rewind online (CartNet) and the same upright spring. What differs:
#   - 4 seats (seat_offsets); the driver sits where the cart's does, so CartNet's driver check holds.
#   - Armour: plank skirts round the hull are a hit box (WagonHide) that rounds wear down; at 0 it is wrecked as a
#     cart is. Its own team's rounds do nothing.
#   - The keg: a keg mine (KegMine calls `wreck`) takes half the full armour and stops the wagon dead; its riders stay
#     on. A second keg breaks it.
# A hero wagon mesh may replace the kit's later (main installs it through HeroRide): every node name it needs is in
# NODES, here and nowhere else.

## Full armour. Three on foot at 15 m with their main guns (the mean sustained damage a second of the round-firing
## mains, about 40) break it in about 10 s, the middle of the 6-15 s band of tests/suites/wagon.gd
const ARMOUR: float = 1200.0
## A keg takes this share of the full armour
const KEG_SHARE: float = 0.5
## The 4 seats: the driver where the cart's sits; two gunners at the sides; one at the stern, higher
const WAGON_SEATS: Array[Vector3] = [Vector3(0.0, 0.95, 0.05), Vector3(-0.5, 1.0, 0.85), Vector3(0.5, 1.0, 0.85), Vector3(0.0, 1.15, 1.5)]
## The plank hide: a box round the hull (not the mule), up to the gunners' hips: heads and shoulders stay open
const HIDE_SIZE := Vector3(1.8, 1.2, 2.6)
const HIDE_AT := Vector3(0.0, 0.8, 0.55)
## Every node name of the wagon, in one place (the hero mesh swap reads these)
const NODES := {
	"body": "Body", # the collision capsule (MuleCart.create)
	"hide": "Hide", # the armour's hit box
	"look": "Look", # the root of every model
	"hull": "Hull", # the kit's hull: the parts of PARTS, by those names
	"mule": "Mule",
	"wheels": ["WheelL", "WheelR"],
	"seats": ["Seat0", "Seat1", "Seat2", "Seat3"], # markers at the seats (driver first)
}
## The hull's parts under NODES.hull: node name -> the kit's GLB (tools/world_kit/escort_kit.py; "%s" = blue / red).
## Every part is baked in the game frame at the cart's origin, so each sits at position zero; SkirtL is SkirtR mirrored
const PARTS := {
	"Deck": "comeback_wagon_deck_%s",
	"Prow": "comeback_wagon_prow",
	"SkirtR": "comeback_wagon_skirt",
	"SkirtL": "comeback_wagon_skirt",
	"Mast": "comeback_wagon_mast",
	"Pennant": "comeback_wagon_pennant_%s",
}

var armour: float = ARMOUR

static func create(cart_team: int, look: bool = true) -> MuleCart:
	var w := ComebackWagon.new()
	w.team = cart_team
	w.name = "ComebackWagon%s" % ("Blue" if cart_team == 0 else "Red")
	w.seat_offsets = WAGON_SEATS
	w.seats = [null, null, null, null]
	var shape := CollisionShape3D.new()
	shape.name = NODES.body
	shape.shape = body_shape()
	shape.transform = body_transform()
	w.add_child(shape)
	var hide := WagonHide.new()
	hide.name = NODES.hide
	hide.wagon = w
	var box := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = HIDE_SIZE
	box.shape = b
	box.position = HIDE_AT
	hide.add_child(box)
	w.add_child(hide)
	for i in WAGON_SEATS.size():
		var seat := Marker3D.new()
		seat.name = NODES.seats[i]
		seat.position = WAGON_SEATS[i]
		w.add_child(seat)
	if look:
		w._build_look()
	return w

## Rounds on the hide (WagonHide): an enemy's wear the armour; at 0 the wagon is wrecked
func take_damage(amount: float, by: Node) -> void:
	if wrecked or amount <= 0.0:
		return
	if by is BaseCharacter and (by as BaseCharacter).team == team:
		return
	armour = maxf(0.0, armour - amount)
	if armour <= 0.0:
		_break(by as BaseCharacter)

## A keg mine (KegMine) or a test: half the full armour gone and the wagon stopped dead; at 0 it is wrecked
func wreck(by: BaseCharacter = null) -> void:
	if wrecked:
		return
	armour = maxf(0.0, armour - ARMOUR * KEG_SHARE)
	if armour <= 0.0:
		_break(by)
		return
	speed = 0.0
	velocity = Vector3(0.0, minf(velocity.y, 0.0), 0.0)

func _break(by: BaseCharacter) -> void:
	armour = 0.0
	super.wreck(by)

# ---- the look -------------------------------------------------------------------------------------------

func _build_look() -> void:
	_look = Node3D.new()
	_look.name = NODES.look
	add_child(_look)
	_mule = Node3D.new()
	_mule.name = NODES.mule
	_look.add_child(_mule)
	_mule.add_child(_model("mule_body", Vector3(0.6, 0.7, 1.4), Vector3(0.0, 1.25, -1.65)))
	for hip in LEG_HIPS:
		var leg := Node3D.new()
		leg.position = hip
		leg.add_child(_model("mule_leg", Vector3(0.16, 1.0, 0.16), Vector3(0.0, -0.5, 0.0)))
		_mule.add_child(leg)
		_legs.append(leg)
	var hull := Node3D.new()
	hull.name = NODES.hull
	_look.add_child(hull)
	for part: String in PARTS:
		var file: String = PARTS[part]
		if file.contains("%s"):
			file = file % ("blue" if team == 0 else "red")
		# no GLB: the deck falls back to one block the hull's size, the other parts to nothing
		var model := _model(file, Vector3(1.6, 0.9, 2.4), Vector3(0.0, 0.85, 0.55)) if part == "Deck" or ResourceLoader.exists(MODELS + file + ".glb") else Node3D.new()
		model.name = part
		if part == "SkirtL":
			model.scale.x = -1.0
		hull.add_child(model)
	for i in WHEEL_AT.size():
		var wheel := Node3D.new()
		wheel.name = NODES.wheels[i]
		wheel.position = WHEEL_AT[i]
		wheel.add_child(_model("cart_wheel", Vector3(0.1, 0.96, 0.96), Vector3.ZERO))
		_look.add_child(wheel)
		_wheels.append(wheel)
	ToonKit.restyle(_look)


## The armour's hit box: rounds (WeaponBase.fire_round, the pellets) meet it before the body and the riders' hips
class WagonHide extends HitBox:
	var wagon: ComebackWagon = null

	func receive_damage(amount: float, attacker: Node = null, _hit_position: Vector3 = Vector3.INF) -> void:
		if wagon and is_instance_valid(wagon):
			wagon.take_damage(amount, attacker)

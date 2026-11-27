class_name CartTuning
extends Resource
# One physics preset for a ride (GAME_DESIGN 10, "the Rocket League way": a force curve, constant mass, no tyre slip,
# forces at the centre, a strong stay-upright, presets apart from the meshes). data/vehicles/mule_cart.tres is the
# mule cart's. tests/suites/cart.gd holds the bands these numbers must keep (turn radius, top speed, braking).

@export_group("Speed")
## Forward top speed, m/s. 11 = 1.7 times the run speed (6.5): camp to the nearest flag on the Small ring is 35-45 m,
## about 6.5 s on foot and 5 s by cart with the boarding, so the cart is a convenience and not a decider.
@export var max_speed: float = 11.0
@export var reverse_speed: float = 4.0
## The force curve: forward acceleration at standstill and at top speed (m/s2), straight between them
@export var accel_low: float = 9.0
@export var accel_high: float = 3.0
@export var reverse_accel: float = 6.0
## Throttle against the way it rolls (m/s2): from top speed to a stop in about 0.6 s
@export var brake: float = 18.0
## No throttle: it rolls out (m/s2)
@export var coast: float = 3.0

@export_group("Steering")
## The tightest turn, at walking speed (m): about 1.25 lengths of mule and cart
@export var min_radius: float = 4.5
## Sideways grip (m/s2): above sqrt(min_radius * lateral_grip) = 7.6 m/s the radius grows as speed^2 / lateral_grip
## (9.3 m at top speed). No slide: the cart always goes where its nose points.
@export var lateral_grip: float = 13.0

@export_group("Body")
@export var gravity: float = 14.7
## The steepest floor it stands and drives on (deg); steeper ground is a wall to it. Under the map routes' 35 deg.
@export var floor_max_angle_deg: float = 32.0
## Tilt follows the ground under the mule's feet and the two wheels as a critically damped spring of this
## angular frequency (rad/s); in the air it levels out (the stay-upright constraint)
@export var tilt_omega: float = 10.0
## A wheel hangs at most this far under the body (a bridge deck or a pier over the water tilts nothing)
@export var wheel_sag: float = 0.35

@export_group("Arrival")
## Seconds from a wreck to the next cart at the camp or a held side flag (GAME_DESIGN 10: respawn 30 s)
@export var respawn_seconds: float = 30.0
## A wreck stays this long before it is cleared away
@export var wreck_seconds: float = 4.0
## An empty cart left away from its pad this long is taken home (it respawns there after respawn_seconds)
@export var abandon_seconds: float = 45.0

extends "res://tests/suites/cart_upright.gd"
# The comeback wagon stays upright (D22, feature escort): the cart's fuzz (cart.gd `_upright`: 1,000 random drives of 6 s
# on each map of the rotation, the same bands) with the wagon as the ride. The wagon drives as the cart (MuleCart.drive);
# its own body and contacts are what this checks. About 6 minutes on an idle core.

const WAGON := "res://scripts/vehicles/comeback_wagon.gd"

## The suite's own watchdog (cart_upright's 3000 s): unit8 and unit9b (feature escort, 2026-11-24) passed every check on
## the cove and then died on the 3000 s watchdog under a loaded machine (load 9 on 16 threads, nice 10), before the other
## maps. A timeout is not a bar (design note 10:13): 3 h holds three maps at that pace; on an idle core it takes minutes
const WATCHDOG_S := 10800.0

func run() -> void:
	if not ResourceLoader.exists(WAGON):
		check("wagon_upright: the ride under the fuzz is the comeback wagon", false, "no scripts/vehicles/comeback_wagon.gd on this build")
		return
	# cart_upright.run's body with the wider watchdog (its own run() sets 3000 s first thing; the base file is not ours)
	timeout_sec = WATCHDOG_S
	SquadCommand.mode_override = "off" # nobody gives orders
	var t0 := Time.get_ticks_msec()
	await _upright()
	metric("part_upright_wall_s", (Time.get_ticks_msec() - t0) / 1000.0)
	SquadCommand.mode_override = ""

func make_cart() -> MuleCart:
	return load(WAGON).call("create", BaseCharacter.Team.BLUE, false)

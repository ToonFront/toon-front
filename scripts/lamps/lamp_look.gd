class_name LampLook
extends RefCounted
# Lane lamps: the numbers of every point light the game makes (blasts, muzzle flashes, lanterns) and the one entry the
# blast sites call. The shader draws a point light as flat toon discs (toon_point in shaders/toon_light.gdshaderinc):
# the engine's attenuation, with omni_attenuation 0, is 1 at the light and 0 at its range; above INNER it is the full
# band, above OUTER the half band. So a light's range sets the discs' size and its energy their brightness.
# Measured on the GPU look check (tests/suites/lamps_look.gd, .runs/HANDOFF.md step 1): a unit 3 m from a blast
# gains >= BAR_LIT_L in Lab L; the KO gold stays brighter than any lit unit.

## The disc edges in the engine's attenuation (keep equal to toon_light.gdshaderinc's LAMP_INNER / LAMP_OUTER)
const INNER := 0.62
const OUTER := 0.18
## The radius of each disc as a share of the light's range (the attenuation (1 - (d/r)^4)^2 at INNER and OUTER)
static func disc_share(edge: float) -> float:
	return pow(1.0 - sqrt(edge), 0.25)

## A keg burst: warm, short range, a short beat. The range shrinks over the beat to `pull` of it (the discs pull in), the
## energy holds for `hold` of it and then fades.
## Ruling L-LOOK1 (main, LOOK sheet 1): the first colours (1, 0.6, 0.3) and (1, 0.82, 0.4) read as a pale bleach at noon:
## the sun-lit red channel is already near full, so a pale light only lifts green and blue (toward white). A deep orange
## adds warmth more than whiteness (look rule "warm": chroma gain >= lightness gain); the energy is raised so the
## light's own luminance (0.2126 R + 0.7152 G + 0.0722 B, times energy) stays at or below the first one's
## (blast 0.73 -> 0.71, muzzle 0.99 -> 0.87) and the units still gain >= BAR_LIT_L (sweeps .runs/m12-m14).
## Ruling L-LOOK3 (main, LOOK2): red-orange pushed the Marine's blue toward the Smuggler's red (look bar "redpush": the
## Marine's a* gains at most 7; red-orange +15..25). Amber (1, 0.6, 0.2) is the one tested hue that passes lit, warm (noon)
## and redpush in both near views; (1, 0.55, 0.15) pushes 8.0 in the shade view (sweep .runs/m18).
const BLAST := {"range": 6.0, "energy": 1.1, "life": 0.38, "hold": 0.35, "pull": 0.35, "color": Color(1.0, 0.6, 0.2), "up": 0.9}
## The own gun's flash (FxRecipes.MUZZLE_LIGHT keeps its place; its colour is here since L-LOOK1). Ruling L-M1 (the design owner, play-test 2: "i didn't
## really notice new muzzle flashes"): the base's 0.05 s blink (3 frames) at range 3.5 lit +1..2 L at 3 m. A flash
## shorter than about 0.1 s looks dimmer the shorter it is (Bloch's law), so the beat is 0.09 s (5 frames at 60 fps)
## and its discs reach the shooter's walls and ground (inner disc 3.4 m round the gun at range 5); the KO bar holds it.
## L-LOOK3: amber as the blast at the lowest tested energy that keeps lit >= 6 (1.0; redpush 4.9); no muzzle hue passes warm
## and redpush together (redder: more push; the warm bar is INFO for the muzzle, ruling L-LOOK3 step 4).
const MUZZLE := {"range": 5.0, "energy": 1.0, "life": 0.09, "hold": 0.5, "pull": 0.6, "color": Color(1.0, 0.6, 0.2)}
## A Lookout's flare (Flare): it hangs FLARE_ENERGY at the start of its hang and fades; one flare light at a time
const FLARE_ENERGY := 0.9
const FLARE_RANGE := 8.0 ## not the 25 m spot radius: each mesh a light touches is one more draw pass
const FLARE_GROUP := &"lamp_flare_lights"
static func flare_light_free(tree: SceneTree) -> bool:
	return tree == null or tree.get_node_count_in_group(FLARE_GROUP) == 0

## A lantern or lit window (Lanterns): warm, short, steady with a slow small flicker (a share of its energy)
const LANTERN := {"range": 4.5, "energy": 0.8, "color": Color(1.0, 0.72, 0.4), "flicker": 0.08}
## How strongly the lanterns light under each light preset (data/maps/light/<name>.tres); a preset not named: off
const LANTERN_LEVEL := {"dusk": 1.0, "fog_morning": 0.7}

## The bar the look check holds a blast to: both units 3 m away gain at least this much Lab L (step 1: the muzzle light
## of the base gave +1 to +2 at 3 m, invisible; 2-3 L is a just-noticeable step: 6 is two of them with room)
const BAR_LIT_L := 6.0

## A keg or mine burst at `at` (the ground point): the blast light of the tree's toon effects, if it draws
static func blast(tree: SceneTree, at: Vector3) -> void:
	var fx := ToonFX.for_tree(tree) if tree else null
	if fx:
		fx.blast_light(at + Vector3.UP * float(BLAST.up))

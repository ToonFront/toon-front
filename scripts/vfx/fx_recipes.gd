class_name FxRecipes
extends RefCounted
# Lane vfx (wave 5): the effects, as data. ToonFX.play() draws a recipe; nothing here draws.
# A recipe is a list of layers, drawn in this order (back to front). A layer:
#   kind   star, tongue, ring, arc (three broken arcs), shard, streak, sheet (a sprite of the VFX atlas), hole, plus, light
#   n      how many (1)          at     metres along the effect's direction (0)     up   metres up (0)
#   t      start delay, s (0)    life   s
#   size   Vector2: length, width at the start (m), the half size of the quad       to   the same at the end (= size)
#   face   cam (0), axis (1: along its own heading), flat (2: in the plane across the direction). Default: by kind
#   fan    degrees off the direction its pieces head to; ring = true spreads them round it
#   arc_deg  Vector2: spread over these degrees only (0 sideways, 90 up), in place of the full turn
#   vary   Vector2: least and most length of its pieces (shares): long and short ones beside each other
#   off    metres from the middle, along its heading, where a piece starts
#   speed  m/s along its heading, drag 1/s, rise m/s2 up
#   pal    palette row           row    the atlas row of a sheet (VfxSheets.ROWS)
#   ink    ink width, px at 1080 (2.2)     core   how deep the light core starts: 0 the edge, 1 none (0.5)
#   shrink  true: gone by size in the last 45 % of its life (sheets)
#   hold   true: moves with the anchor (a muzzle), else it stays in the world
# Three stages, each recipe: the first layers pop small and bright (anticipation), then the main shape, then what is
# left of it (rings break, shards thin, puffs shrink).

enum Pal { GUN, BLAZE, PEA, BODY, HEAD, HEAL, DUST, SMOKE }
const RAW := 31
const SHEETS: Array[StringName] = [&"powder_smoke", &"starch_puff", &"tea_leaves", &"water_splash", &"keg_blast", &"muzzle_flash"] ## VfxSheets.ROWS
## core, rim, ink of each palette row
const COLORS: Array[Color] = [
	Color("fff6d8"), Color("ffb02e"), Color("3a1608"),
	Color("ffe08a"), Color("ff5a1f"), Color("3a0c05"),
	Color("f2ffd0"), Color("8fd14f"), Color("16300f"),
	Color("ffffff"), Color("ffc928"), Color("1b1420"),
	Color("ffffff"), Color("ff3d8b"), Color("2a0618"),
	Color("f4ffe6"), Color("4fd05a"), Color("0c2c16"),
	Color("efe2c0"), Color("bd9f6e"), Color("4a3721"),
	Color("fbf7ea"), Color("c9c3b4"), Color("8a8276"),
]

## The flash of the player's own gun may be this much of its full size (it is near the lens)
const OWN := 0.8
## An other unit's flash grows with the distance from the camera (it must read at 30 m), this much at most
const FAR_GAIN := 1.35

## Weapon id (data/weapons/<id>.tres) -> its muzzle. Every life of a flash layer ends before frame 5 (0.066 s).
const MUZZLE := {
	&"long_rifle": [ # a long thin tongue, two pan vents, sparks, a wisp
		{"kind": "shard", "n": 2, "fan": 80.0, "ring": true, "off": 0.17, "life": 0.055, "size": Vector2(0.18, 0.06), "pal": Pal.GUN, "ink": 0.8, "core": 0.6, "hold": true},
		{"kind": "tongue", "at": 0.42, "life": 0.06, "size": Vector2(0.48, 0.15), "pal": Pal.GUN, "ink": 0.9, "core": 0.5, "hold": true},
		{"kind": "star", "at": 0.06, "life": 0.05, "size": Vector2(0.16, 0.16), "to": Vector2(0.2, 0.2), "pal": Pal.GUN, "ink": 0.8, "core": 0.4, "hold": true},
		{"kind": "sheet", "row": &"powder_smoke", "n": 3, "t": 0.06, "fan": 50.0, "at": 0.18, "life": 0.45, "size": Vector2(0.06, 0.06), "to": Vector2(0.13, 0.13), "speed": 0.9, "drag": 3.0, "rise": 1.1, "pal": Pal.SMOKE, "ink": 0.7, "shrink": true},
	],
	&"pug_pistol": [ # a short fat star that throws three sparks
		{"kind": "shard", "n": 3, "fan": 80.0, "ring": true, "vary": Vector2(0.7, 1.2), "off": 0.16, "t": 0.015, "life": 0.05, "size": Vector2(0.1, 0.035), "speed": 2.6, "pal": Pal.BLAZE, "ink": 0.6, "core": 0.6, "hold": true},
		{"kind": "tongue", "at": 0.16, "life": 0.045, "size": Vector2(0.2, 0.11), "pal": Pal.GUN, "ink": 0.9, "core": 0.5, "hold": true},
		{"kind": "star", "at": 0.04, "life": 0.05, "size": Vector2(0.2, 0.2), "to": Vector2(0.25, 0.25), "pal": Pal.GUN, "ink": 0.8, "core": 0.4, "hold": true},
		{"kind": "sheet", "row": &"powder_smoke", "n": 1, "t": 0.05, "at": 0.12, "life": 0.35, "size": Vector2(0.06, 0.06), "to": Vector2(0.11, 0.11), "speed": 0.5, "drag": 3.0, "rise": 0.9, "pal": Pal.SMOKE, "ink": 0.7, "shrink": true},
	],
	&"blunderbuss": [ # a wide fan and a fat smoke ring
		{"kind": "tongue", "n": 5, "fan": 32.0, "ring": true, "off": 0.2, "life": 0.055, "size": Vector2(0.19, 0.08), "pal": Pal.BLAZE, "ink": 0.7, "core": 0.5, "hold": true, "shrink": true},
		{"kind": "star", "at": 0.06, "life": 0.05, "size": Vector2(0.16, 0.16), "to": Vector2(0.2, 0.2), "pal": Pal.GUN, "ink": 0.8, "core": 0.4, "hold": true},
		{"kind": "sheet", "row": &"powder_smoke", "n": 4, "t": 0.06, "fan": 70.0, "ring": true, "at": 0.2, "off": 0.1, "life": 0.5, "size": Vector2(0.07, 0.07), "to": Vector2(0.16, 0.16), "speed": 1.0, "drag": 3.0, "rise": 0.8, "pal": Pal.SMOKE, "ink": 0.7, "shrink": true},
	],
	&"peashooter_smg": [ # no powder: a green pop
		{"kind": "shard", "n": 3, "fan": 75.0, "ring": true, "vary": Vector2(0.7, 1.2), "off": 0.12, "t": 0.015, "life": 0.045, "size": Vector2(0.09, 0.035), "speed": 2.6, "pal": Pal.PEA, "ink": 0.6, "core": 0.6, "hold": true},
		{"kind": "arc", "at": 0.06, "life": 0.05, "size": Vector2(0.12, 0.12), "to": Vector2(0.24, 0.24), "pal": Pal.PEA, "ink": 0.7, "core": 0.6, "hold": true},
		{"kind": "star", "at": 0.03, "life": 0.045, "size": Vector2(0.17, 0.17), "to": Vector2(0.2, 0.2), "pal": Pal.PEA, "ink": 0.8, "core": 0.4, "hold": true},
	],
	&"keg_mortar": [ # a thump: a ring of smoke
		{"kind": "ring", "at": 0.1, "life": 0.06, "size": Vector2(0.1, 0.1), "to": Vector2(0.26, 0.26), "pal": Pal.SMOKE, "hold": true},
		{"kind": "star", "at": 0.05, "life": 0.05, "size": Vector2(0.15, 0.15), "pal": Pal.BLAZE, "ink": 0.8, "core": 0.4, "hold": true},
		{"kind": "sheet", "row": &"powder_smoke", "n": 5, "t": 0.05, "fan": 85.0, "ring": true, "at": 0.15, "off": 0.12, "life": 0.6, "size": Vector2(0.1, 0.1), "to": Vector2(0.2, 0.2), "speed": 1.3, "drag": 4.0, "rise": 0.5, "pal": Pal.SMOKE, "ink": 0.7, "shrink": true},
	],
}
## The light of the player's own shot (an other unit's lights nothing: it lit half of the foe it came from)
const MUZZLE_LIGHT := {"kind": "light", "at": 0.2, "life": 0.05, "energy": 0.9, "range": 3.5, "color": Color(1.0, 0.82, 0.4)}

## A hit on a body, by damage (hit_size): `behind` layers are drawn behind the body (the body hides their middle, the
## points stand out round it), so only the small core covers it.
const HIT := {
	&"small": [
		{"kind": "star", "behind": 0.5, "life": 0.08, "size": Vector2(0.42, 0.42), "to": Vector2(0.5, 0.5), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "shard", "n": 4, "ring": true, "fan": 72.0, "vary": Vector2(0.5, 1.35), "behind": 0.45, "off": 0.42, "life": 0.28, "size": Vector2(0.25, 0.1), "speed": 2.6, "drag": 9.0, "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "star", "life": 0.1, "size": Vector2(0.1, 0.1), "to": Vector2(0.12, 0.12), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
	],
	&"medium": [
		{"kind": "star", "behind": 0.5, "life": 0.09, "size": Vector2(0.55, 0.55), "to": Vector2(0.68, 0.68), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "arc", "behind": 0.5, "life": 0.2, "size": Vector2(0.4, 0.4), "to": Vector2(0.72, 0.72), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "shard", "n": 6, "ring": true, "fan": 74.0, "vary": Vector2(0.5, 1.35), "behind": 0.45, "off": 0.46, "life": 0.28, "size": Vector2(0.27, 0.1), "speed": 3.2, "drag": 8.0, "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "star", "life": 0.12, "size": Vector2(0.11, 0.11), "to": Vector2(0.14, 0.14), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
	],
	&"large": [
		{"kind": "star", "behind": 0.5, "life": 0.1, "size": Vector2(0.55, 0.55), "to": Vector2(0.75, 0.75), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "arc", "behind": 0.5, "life": 0.26, "size": Vector2(0.55, 0.55), "to": Vector2(1.05, 1.05), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "shard", "n": 9, "ring": true, "fan": 76.0, "vary": Vector2(0.5, 1.35), "behind": 0.45, "off": 0.52, "life": 0.34, "size": Vector2(0.34, 0.12), "speed": 4.2, "drag": 7.0, "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
		{"kind": "star", "life": 0.12, "size": Vector2(0.12, 0.12), "to": Vector2(0.15, 0.15), "pal": Pal.BODY, "ink": 0.8, "core": 0.88},
	],
	&"head": [ # a crown over the head
		{"kind": "star", "behind": 0.35, "life": 0.12, "size": Vector2(0.5, 0.5), "to": Vector2(0.65, 0.65), "pal": Pal.HEAD, "ink": 0.8, "core": 0.88},
		{"kind": "arc", "behind": 0.35, "t": 0.05, "life": 0.26, "size": Vector2(0.35, 0.35), "to": Vector2(0.95, 0.95), "pal": Pal.HEAD, "ink": 0.8, "core": 0.88},
		{"kind": "shard", "n": 7, "arc_deg": Vector2(20, 160), "fan": 78.0, "vary": Vector2(0.5, 1.35), "behind": 0.35, "off": 0.4, "life": 0.34, "size": Vector2(0.3, 0.1), "speed": 3.6, "drag": 7.0, "pal": Pal.HEAD, "ink": 0.8, "core": 0.88},
		{"kind": "star", "life": 0.1, "size": Vector2(0.1, 0.1), "to": Vector2(0.12, 0.12), "pal": Pal.HEAD, "ink": 0.8, "core": 0.88},
	],
}
const HIT_FAR_GAIN := 1.5
const HIT_MEDIUM := 20.0
const HIT_LARGE := 45.0

const HOLE := [{"kind": "hole", "at": -0.02, "life": 6.0, "size": Vector2(0.07, 0.07), "pal": Pal.DUST, "ink": 8.0}]

## The signs over the pot grow with the distance from the camera this much at most: a heal is read at 30 m
const HEAL_FAR_GAIN := 3.0

const HEAL_START := [
	{"kind": "ring", "up": 0.5, "face": 0, "life": 0.25, "size": Vector2(0.2, 0.2), "to": Vector2(0.75, 0.75), "pal": Pal.HEAL},
	{"kind": "plus", "n": 5, "ring": true, "fan": 60.0, "up": 0.6, "off": 0.3, "life": 0.45, "size": Vector2(0.06, 0.06), "speed": 2.4, "drag": 4.0, "rise": -2.0, "pal": Pal.HEAL, "ink": 0.8, "core": 0.6, "shrink": true},
]
const HEAL_TICK := [
	{"kind": "plus", "n": 3, "ring": true, "fan": 25.0, "up": 0.65, "off": 0.25, "life": 0.7, "size": Vector2(0.06, 0.06), "speed": 1.3, "drag": 1.5, "pal": Pal.HEAL, "ink": 0.8, "core": 0.6, "shrink": true},
]
const HEAL_STEAM := [
	{"kind": "sheet", "row": &"starch_puff", "up": 0.6, "fan": 14.0, "life": 1.0, "size": Vector2(0.08, 0.08), "to": Vector2(0.17, 0.17), "speed": 0.8, "pal": Pal.HEAL, "shrink": true},
]
const HEAL_END := [
	{"kind": "ring", "up": 0.4, "face": 0, "life": 0.3, "size": Vector2(0.6, 0.6), "to": Vector2(0.1, 0.1), "pal": Pal.HEAL},
	{"kind": "sheet", "row": &"starch_puff", "n": 4, "ring": true, "fan": 70.0, "up": 0.3, "off": 0.2, "life": 0.4, "size": Vector2(0.14, 0.14), "to": Vector2(0.26, 0.26), "speed": 1.4, "drag": 4.0, "pal": Pal.HEAL, "shrink": true},
]

static func muzzle(weapon_id: StringName) -> Array:
	return MUZZLE.get(weapon_id, MUZZLE[&"pug_pistol"])

static func hit_size(damage: float, head: bool) -> StringName:
	if head:
		return &"head"
	return &"small" if damage < HIT_MEDIUM else (&"medium" if damage <= HIT_LARGE else &"large")

class_name BreakableList
extends Resource
# Lane breakable: which cover props of one map break, and how each kind breaks (data/breakables/<map id>.tres).
# A map with no file has no breakables. Read by scripts/world/breakables.gd at map load; the map scene is not edited.

## kind id -> {band: the damage a stage takes (a blast at the foot gives 100), bullet: what a round is worth against
## this stuff (1.0 wood: ROUNDS_A_STAGE rounds a stage; sand soaks), stuff: "wood", "stone" or "sack" (the step's
## sound and pieces), states: [S0 .. the ruin], each {model: the stage's mesh (a path; "" keeps the prop's own look),
## cover_m: its collider's height (0 keeps the prop's own colliders), wear: marks of wear on the prop's own look}}
@export var kinds: Dictionary = {}
## Each prop: {node: its path under the map's root, kind: a key of `kinds`}. Listed in mirrored pairs (west, east).
@export var props: Array[Dictionary] = []

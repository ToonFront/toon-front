# Map kit: how to make a map in a day

A map is three files and a gate:

| File | What it holds |
|---|---|
| `data/maps/<id>.tres` | The map as data (`scripts/map_def.gd`, class `MapDef`): name, one-line pitch, bounds, the three flags, the two camps, tickets, flank lanes, the light preset, ground shader numbers, ambient zones, the test spots, the sim targets |
| `scripts/maps/<id>_map.gd` | Only when the ground is not plain: `extends MapDef`, overrides `height(x, z)` (pure, mirrored: read `absf(x)`) |
| `tools/map_kit/layouts/<id>.json` | The west half of the map, piece by piece. `build_scene.py` writes the scene from it and mirrors the east half |
| `scenes/environment/map_<id>.tscn` | Written by `build_scene.py`. Do not edit it by hand: edit the layout and build again |

Then add the data file to `ROTATION` in `scripts/map_registry.gd`. Nothing else in code changes: the match, the
bots, the HUD, the terrain, the shaders, the sea, the wildlife and the checks read the active `MapDef`.

Worked examples, each built from one sentence in one session: Lighthouse Point (`data/maps/lighthouse.tres`,
`scripts/maps/lighthouse_map.gd`, `layouts/lighthouse.json`: a headland, a hill, dusk) and Fog Harbour
(`fog_harbour.tres`, `fog_harbour_map.gd`, `layouts/fog_harbour.json`: a walled town, two river arms with
bridges, a gatehouse to walk through, depth fog).

## The steps

All commands from the project root. Always `-j 4` (other agents share the machine).

### 1. Sentence -> numbers (30 min)

Write the pitch, then fix the numbers before any piece:

- **Size.** 1,300 to 2,000 m2 a player at 5 v 5 (PRD 3.2): 13,000 to 20,000 m2 of walkable ground. Smugglers' Cove is
  159 x 94 m (1,495 m2 a player); Lighthouse Point is 140 x 94 m (1,316). `map_defs` fails outside the band.
- **Flags.** A (west), B (on the middle line), C (west mirrored). A to B 30 to 40 m, camp to the nearest flag
  about 35 to 45 m. Draw the capture circles (7.5 m) first: everything else goes round them.
- **Camps.** Small and plain, at the ends (x = +-60 or so). Keep the formation rectangle clear: camp x +-(1..6),
  z -4..+4 (`GameManager.SQUAD_SLOTS` and `LEADER_SLOT`), and list it in `test_spots`.
- **Flank lanes.** `flank_lane_z`: the z of the two side lanes (north and south of the flags). Bots that flank go
  there first, so keep each lane within about 15 m of the flags it serves: a lane far behind them sends a bot
  out and straight back the same way, and the sims count that as stuck (Lighthouse Point at +-38: two "stuck"
  bots in 24 matches; at +-30: none).
- **Ground.** The plain `MapDef.height` is level ground with cliffs behind the walls and a beach in the south. For
  a hill or a plateau write `<id>_map.gd`. Rules that the checks hold you to: pure and mirrored; slopes under 35
  degrees on every route; no sharp rim (a kink between two slopes makes the 1 m terrain collider miss the function
  by 10 to 15 cm: use `smoothstep` for a hill's side, not a straight cone); the south runs under the sea at least
  5 m past the south wall; past the other walls either cliffs (at least 6 m, over 50 degrees: the Cove) or the sea.
  A headland (Lighthouse Point) drops 4 m over 6 m past every wall, measured as the distance outside the play
  rectangle so the corners are round (a `max` of the sides makes a crease the collider misses by half a metre).
  The walls stay where they are, as invisible colliders. The sea's foam follows the waterline on every side.
- **Water inside the map** (Fog Harbour's river arms). Ground below `sea_level` shows the sea, so a river is a
  channel in the height function. Make it one a unit wades through: shallow (1 m), one smooth curve from lip to
  lip (the 6 cm collider limit holds for depth / half-width^2 up to about 0.05: 1 m deep, 9 m wide), and it needs
  no barrier, no navmesh cut and nobody gets trapped in it. Run it along x or z through the whole map.
  A bridge is a kit piece that stands IN the channel (`kit/drawbridge`, `kit/stone_bridge`: the deck 1 m above
  the piece's origin, a solid block under it): put it on the channel's centre line, and keep the channel 1 m deep
  and as wide as the deck is long. Units walk the deck's collider; the navmesh joins it to both banks.
- **Light.** Pick a preset in `data/maps/light/` (`noon.tres`, `dusk.tres`, `fog_morning.tres`) or copy one. Fog
  is exponential (noon, dusk) or depth fog (`fog_mode = 1` with a begin, an end and a curve; `fog_density` is then
  the most it ever takes): either way `static_lint` wants it under 20 % at 20 m, so a fight stays readable. Depth
  fog also draws in the web build: step 8 proves it. A new sun:
  `MapLight.basis_toward(elevation_deg, bearing_deg)` prints the basis. Keep the sun on the middle line's axis
  (bearing 0 or 180) so neither team looks into it. The preset's `sun_elevation_range` must hold its sun.
- **Tickets.** Start from 150 on a smaller map, 165 on the Cove's size; step 4 tunes it.

Copy `data/maps/lighthouse.tres` as the starting data file and change the numbers.

### 2. Layout -> scene (2 h)

Write `layouts/<id>.json` (its header comment in `build_scene.py` lists every key). The rules:

- **Author the west half only** (x < 0). Each piece becomes `<Name>West` and its twin `<Name>East` at (-x, z),
  turned to -yaw. Pieces on the middle line go in `middle` and must be symmetric themselves.
- **Mirrored collision, different art.** A twin may wear other art (`east_scene`) only with the same collision:
  - twin kit pieces with one chassis: `kit/bastion_breach` and `kit/cargo_wall` (8 m wall, 3.2 m ends, 1.2 m
    breach), `kit/bastion_tower` and `kit/warehouse` (a closed 10 x 6 m building, 4.6 m box and navmesh
    footprint: a stone gun tower with a fallen corner, a timber warehouse with a hoist), `kit/flag_pole_blue` and
    `kit/flag_pole_red`, `kit/stall_blue` and `kit/stall_red` (and `kit/fish_stall`), and Fog Harbour's pairs:
    `kit/fort_wall` and `kit/river_wall` (8 x 1.6 m, 4.5 m), `kit/gate_tower` and `kit/fish_shop` (a closed
    4 x 4 m block), `kit/gate_span` and `kit/market_roof` (a room and roof over a 5 m passage, from 4.2 m up:
    two towers and a span make a gatehouse, two shops and a roof a market arcade), `kit/drawbridge` and
    `kit/stone_bridge`; `kit/bastion_tower` also twins `kit/fish_hall`, `kit/gate_rack` (an arms table) twins
    the stalls, and `kit/fish_crates` / `kit/fish_barrow` stand in for sandbags and a cart on a given box. A new pair: two functions in
    `tools/world_kit/props.py` on one set of numbers, two wrapper scenes with the same colliders, one line in
    `TWINS` in `build_scene.py`;
  - any two other props: give the piece a `given_box` [x, y, z]; both twins then collide as that box
    (`KitPiece.ColliderFrom.GIVEN_BOX`). Size it from the larger prop (the probe prints every prop's size).
  - a hero prop used on both sides also needs a `given_box`: its collider is made from its own mesh, which is not
    symmetric, so the twin's footprint would not mirror.
- **Each flag its own place.** Name each flag's set piece in the data file (`set_piece` on the flag: a point on the
  gatehouse, the bell tower, the market arcade). `map_shots.gd` aims the flag's eye shot at it and stands the flag
  shot behind the pole; `static_lint` checks it is in sight from the pole, and that A and C do not show the same
  things toward it (`MapProbe.seen_kinds`, each kind weighted by how much of the view it fills; under 0.35 alike).
  A mirrored map passes only when the twins wear different art: a pair of the same kit piece on both sides
  (a hut, sandbags, a store) counts as the same thing. Fog Harbour failed this at 0.89 with the same red-roof
  cottages and sandbags at both flags; with a guard tower, arms tables and a drawbridge at A and a fish hall,
  fish stalls, crates and a barrow at C it is 0.005. Keep the period too: no motor vehicles (the `rum_wagon` hero
  prop reads as one).
- **Set pieces round the flags.** Two or three big pieces (a hall, a warehouse, a ruin, a lighthouse) within 10 m
  of each pole, low cover inside the circle, open on one side. Stand at the flag: you must see a building within
  25 m (`static_lint` checks it from 1.6 m eye height). Spawns get a plain camp: a tent, a flag pole, a few crates.
- **Small dressing has a draw distance** (`draw_distance` in the layout, per scene): it is the render budget's
  lever.
- **Avoid wedge slots.** A piece with a gap a unit can step into but not through (a stall's counter and its back
  posts) traps bots: give it a solid `given_box`. Between two buildings leave a street of 3.5 m or more, or none.
- **A twin's art may face another way** (`east_yaw`: a shop front toward its square where the mirror would turn it
  to the river). Only for a square block: the collision must still be the mirror image, and `static_lint` checks.
- **A covered passage** (a gate, an arcade) is fine: the checks take a navmesh cell with a roof over it as a floor
  when a unit has air to stand in, and it must be reachable like any other cell. Give the roof a slope over 45
  degrees (a hull collider), so no navmesh grows on top.
- **Art outside the walls** (piers, ships, rocks in the sea) goes in `dressing`: never mirrored, never on the
  navmesh. Far rocks on the horizon go in `scenery`.

```bash
python3 tools/map_kit/build_scene.py tools/map_kit/layouts/<id>.json
godot --headless --import --path .
tools/check.sh
```

A hand-edited scene (the Cove) is kept mirrored by `python3 tools/map_kit/mirror.py <scene> [--write]`.

### 3. Probe and plot (10 min, repeat after every layout change)

```bash
godot --headless --path . --script tools/map_kit/probe.gd -- map=<id> out=/abs/probe.json
python3 tools/map_kit/plot.py /abs/probe.json /abs/plot.png
```

Look at the plot before any check: height shading and contours, every collider footprint (buildings orange),
capture circles (green when the flag sees a building, red when it sees none), camps, flank lanes (dashed), the
test spots (red; a black cross is a blocked one), the bots' routes, and navmesh cells not reachable from both
camps (magenta). The probe line says the same in numbers.

### 4. The gate (15 min)

```bash
GODOT=godot tests/run_all.sh --only static_lint,map_defs,map_terrain --map <id> -j 4
```

`static_lint` checks every map of the rotation: floor without holes, closed walls, navmesh 100 % reachable from
both camps with no pocket cells, every route clear for a 0.5 m capsule, mirrored footprints and navmesh, test
spots clear, a building in sight of every flag, the light inside its preset, and on a map with sea on three or four
sides the sea in sight from every flag on at least two sides (a fan of rays from 1.6 m eye height; the invisible
walls do not count). `map_defs` checks the data and that a match takes
it. `map_terrain` checks the ground of the `--map` map.

### 5. 24 simulated matches (15 min of wall time at -j 4)

```bash
GODOT=godot tests/run_all.sh --only sim_match --map <id> --seeds 24 -j 4 --keep
```

The report's DESIGN TARGETS come from the map's `sim_targets` (median combat distance, match length, blue win
share, stuck bots). Read every `STUCK` line in the kept logs: each names a bot, its position and what it touched.
Tune in this order: stuck spots (layout), fairness (layout), match length (tickets). When blue and red differ,
look at the flag time shares per flag (`sim_match.flag_<id>_blue_share`): the flag whose shares differ is where
the map is not fair. A west/east test: swap `blue_camp` and `red_camp` in a scratch copy and run again; if the
same side still wins, the cause is not the map.

### 6. Screenshots and the render budget (10 min)

```bash
dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display <your-name> -- \
  sh -c 'env -u WAYLAND_DISPLAY timeout 240 godot --display-driver x11 --path . --script tools/map_kit/map_shots.gd -- map=<id> out=/abs/dir'
```

It shoots the overview, each camp, and each flag twice (eye height at the pole, and the set piece from 12 m) and
prints one `RENDER` line a view: draw calls, primitives, GPU and CPU ms, OK or OVER against 900k primitives and
6 ms GPU. Look at every PNG. GPU ms is only meaningful on a quiet machine: another engine rendering on the same
GPU doubles it; primitives are not affected. Over budget: draw distances on small dressing, a shorter
`shadow_max_distance` in the light preset (a low sun pulls in casters from far away), fewer hero props in the
flags' views, and on a level map `ground_casts_shadows = false` in the data file (the terrain is drawn again in
each of the four shadow cascades: Fog Harbour's flag views lost about 140k primitives with it). Keep `timeout` inside the `sh -c`: a script error leaves Godot open and the compositor with it.

### 7. The web build, when the map has a new look (5 min)

A new light or shader must also draw in the web build (Compatibility renderer, WebGL2). Build from a throwaway
copy whose `ROTATION` starts with the new map (never commit that), then load it in headless Chrome:

```bash
rsync -a --exclude .git --exclude .godot --exclude build_web ./ /abs/copy/   # then reorder ROTATION in the copy
(cd /abs/copy && tools/web_build.sh)
node tools/map_kit/web_smoke.mjs /abs/copy/build_web /abs/shot.png 60
```

It prints the page's console and saves a screenshot after 60 real seconds. Exit 0: no error besides the Pointer
Lock one (a headless run cannot click). Look at the picture: the fog, the sky and the water are the map's.

### 8. Done

Full suite on the Cove (`tests/run_all.sh --seeds 6 -j 4`) still GREEN with unchanged sim numbers, `tools/check.sh`
exit 0, and the new map's gate, sims and budget as above. Commit.

## Files

| File | Use |
|---|---|
| `build_scene.py` | layout JSON -> map scene; the east half mirrored by construction |
| `mirror.py` | keep a hand-edited scene's east twins on the mirror of their west pieces |
| `probe.gd` | headless: one map measured as the checks measure it -> JSON |
| `plot.py` | the probe's JSON -> top-down PNG |
| `map_shots.gd` | windowed: the shot list of a map from its MapDef, with RENDER lines and PNGs |
| `web_smoke.mjs` | a web build in headless Chrome: console lines and a screenshot (Node 22, nothing to install) |
| `layouts/*.json` | the maps' layouts |
| `../../tests/lib/map_probe.gd` | the measurements (footprints, buildings, what a flag sees, blocked spots), shared by the suites and these tools |

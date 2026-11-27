---
id: 202610-toon-front-play
title: "Toon Front: how to play"
type: note
domain: personal
tags: [godot, game, fun-project]
status: active
created: '2026-10-05'
updated: '2026-11-22'
source: ''
related: []
parent: ''
---

# Toon Front: how to play

## Run it

Godot 4.3 is installed at `~/.local/share/godot-4.3/` and linked as `godot` on the PATH.

```bash
cd toon-front
godot --headless --import --path .   # first time only; if it segfaults, run it again (known glTF import flake)
godot --path .                       # play
godot --editor --path .              # or open the editor and press F5
```

Saved settings (`user://settings.cfg`) stay in the folder the game's old title made: `project.godot` sets
`config/custom_user_dir_name`, so a new title never orphans them. The web build keeps them in the browser either way.

The match is 5 v 5 Conquest on the Smuggler's Cove map: you and 4 Marine bots against 5 Smuggler bots.
The first side to run out of tickets loses. Every spawn and respawn costs a ticket, and holding 2 flags (or 3, faster) bleeds the enemy's tickets.

## The front door

The game opens on the front door (`scenes/front/front_door.tscn`, `scripts/front/`): the title and one PLAY button.

- **First visit:** PLAY opens the beginner room, an offline match on the first map: you and 4 bot mates against 5
  Deckhand bots, with 3 tips. After the first win there, or after its second match, the game says once that you are
  ready, and the next PLAY goes to the public queue.
- **Online:** PLAY joins the match server and takes a bot's seat. No answer within 5 s, a refusal or no server: the
  offline match. The public server is the project setting `toon_front/front/server_url`, the Railway server since
  gate L (2026-11-25), so the page and the installed app play online by default; for a test,
  `godot --path . -- server_url=ws://127.0.0.1:9080`, or `?door=1&server=ws://...` in the page address. Showing the
  door already sends a wake ping, so a sleeping server wakes while you read. While that ping is still unanswered,
  PLAY says "Waking the server..." and waits up to 20 s from the ping before it plays offline.
- **A friend:** online, the pause menu has "Copy invite link". The link (`?party=<CODE>`) opens the door with "Ann
  invited you" and seats the friend on Ann's side, in a bot seat; a party is up to 4. The party's host may set "All on
  one side" (every human on one team, the bots on the other) when nobody outside the party is in the room.
- **Credits** and **About** are links under the button; `tools/web/about.html` is the about page next to the legal pages.
- `-- server`, and a client named directly (`-- connect=...`, or `?server=` in the page as in NET.md), skip the door.
  The device remembers the first session in `user://front.cfg` (matches played, beginner room, graduation; no id).

## Controls

| Key | Action |
|---|---|
| W A S D | Move |
| Mouse | Look (a click captures the cursor) |
| Left mouse | Shoot (hold for full auto on the SMG) |
| Right mouse | Aim down sights: tighter cone, closer camera, slower turn |
| Space | Jump (it still fires 0.1 s after you run off a ledge, and 0.12 s before you land) |
| R | Reload |
| 1 / 2 | Musketoon / Pug Pistol |
| E | Field Bandage (heals 40 HP over 3 s; taking damage delays the next heal tick) |
| Q | Blazing Barrel (6 s: your bullets set enemies on fire) |
| F | Your role's tool (button 1, first in the ability row) |
| G | Get on or off your team's mule cart (the reins first, then the two shooting seats); at your camp's keg pile take a keg mine, away from it place the keg you carry |
| C (hold) | Squad orders: the order wheel. Look to pick, let go to give the order; a short tap repeats the last one |
| Tab (hold) | Scoreboard: kills, deaths and flags for both squads; every bot carries a BOT tag. Right-click: report or mute a player (`SAFETY.md`) |
| 3 / 4 (or a tap on a card) | Pick a crew perk when the crew levels up (8 s, then the marked default is taken) |
| Esc or P | Pause menu: mouse sensitivity, volume, bot difficulty (every bot in the room, your mates too; from the next match: a match keeps its bot tier), Accessibility, report a player, restart, quit. In a browser Esc ends the mouse lock, which pauses too |

## The mule cart

Each team has one mule cart on the Small ring maps: a driver and two who shoot. It stands at the camp, and after a
wreck it comes back in 30 s at the camp or at a side flag the team holds. The driver steers with W A S D and cannot
shoot. A keg mine stops an enemy cart that rolls over it; take one at the keg pile by the camp.

## Escort (a Featured mode, on the Cove)

`godot --path . -- map=cove mode=escort` (or the pause menu's Mode row on the Cove). Two attacks: the Marines push
the mule cart from their camp through flags A, B and C; then the Smugglers push it the mirror way. The cart has no
driver: it moves while an attacker stands within 3 m of it and no defender does, and after 10 s alone it rolls back,
never past the last flag. Each attack has 4 min on the clock, +2 min at A and at B; C is the delivery. A delivery
beats none, the faster delivery wins, otherwise the cart that got further. The rules are in `scripts/modes/escort_mode.gd`.

## Squad orders

Each team has a commander that gives its bots orders. The order set is small: hold, push, flank, follow, defend a
flag, take a flag (`scripts/command/squad_order.gd`). The scripted commander (`scripts/command/scripted_commander.gd`)
is on for both teams, also on a match server. Every 2-4 s it reads the flags, the tickets and where everybody is:

- A flag the enemy threatens while the squad is elsewhere keeps one defender.
- The rest go together for the flag that adds most to the ticket bleed. When the direct route is contested, one of
  them goes down a side lane.
- A bot on its way to a flag is never called back. The others (back from the dead) gather at the nearest flag the
  team holds and set out as one wave: a beaten squad does not go back in one by one.
- With every flag held the squad guards the front flag.
- An order stands for at least 6 s, unless its flag changes owner or the bot falls.

You command the four bots of your own squad. Hold **C**: the wheel opens, the game goes on. Move the mouse toward
a segment and let go.

| Segment | What your squad does |
|---|---|
| Auto | The scripted commander leads again |
| Follow me | Stays within a few metres of you |
| Push | Attacks the nearest flag you do not hold, by the direct route |
| Flank | Goes for that flag down a side lane |
| Defend | Guards the flag nearest to you |
| Take | Captures the flag you look at (or the nearest you do not hold) |
| Hold | Stays: at a flag you hold when one is near, else where each bot stands |

- Your order stands until you pick Auto. A short tap of C gives the last order again (Defend and Take then use
  where you stand and look now).
- The line above your health shows the order (`[C] Squad: Defend A`). The minimap marks the flag it names with a
  ring and an arrow.
- Under every order a bot still fights what it sees, breaks off to bandage and takes cover to reload. A bot on
  guard goes to the side of a mate who is in a fight, and bandages itself when it is hurt and nothing threatens.
- On touch: the ORD button on the left edge. Press it, drag toward a segment, lift. A tap repeats the last order.
- Online there is no wheel: the server's commanders lead both teams (orders are not in the protocol yet).
- For tests and sims: `godot --path . -- commander=both|blue|red|off` (default both). With `off` the bots decide
  alone, as they did before there were commanders.

## The commanders' voice

Each side's commander talks on the radio: Commodore Puddifoot (Marines, from his bath on the flagship) and Aunt Rook
(Smugglers, at the Leaky Kettle). A painted radio card at the bottom centre shows who speaks, with the line as a
subtitle; the voice is placeholder toon gibberish until the recorded lines come.

- They speak at the start, when their plan changes, when a flag changes hands, when tickets drain or run low, and
  when three of a crew are down. Lines come from a written bank (`data/commander/bank.tres`, 36 lines) and name only
  facts of the match (flags, counts, the order); never a player.
- You hear your own commander. While the other side holds no humans (always, offline) you also hear theirs, marked
  INTERCEPTED. A subtitle stays up at least its reading time (12 characters a second, 1.5 s at least).
- They remember your crew (matches played, the flag you took first, the last result): for the session, and on this
  device only after "Yes" to the statistics question.
- The Test 1 switch: `godot --path . -- voice=character|announcer|off` (a server passes its choice to its clients).
  `announcer` says the same lines at the same moments as plain text, with no character on the card.
- The voice has its own bus (Voice). Code and the check list: `scripts/commander_voice/`, `tests/suites/commander_voice.gd`.

## What you see

- **Top banner.** Tickets for both sides and the three flags. A badge's frame is the owner's colour, its fill is how far the capture has gone, amber and pulsing means both sides are in the zone. "bleeding" appears under the side that is losing tickets to the flags.
- **Under the banner.** Flag news, and inside a zone its name with "capturing", "contested" or "secured" and a bar.
- **Top right.** The kill feed. Rows that involve you are highlighted; a bot's name is followed by a BOT tag.
- **Crosshair.** The four ticks stand at the edge of your cone of fire: they open with a long burst and close when you aim.
  The first round after a short pause (0.25 s; the pistol 0.43 s, so tapping it at full rate is no pause) goes exactly
  where the crosshair points; a held trigger keeps the cone. No round does random damage: a hit is the weapon's torso or head number.
- **Teams.** Every Trooper has an outline in its team's colour. Mates carry a chevron (a triangle) that shows through walls; enemies a diamond with a dark rim, the same size on screen at any distance, shown only while you can see the enemy's head or chest (never over cover).
- **Hit marker and numbers.** White X and tick for a body hit, red X and ping for a headshot; gold numbers with "!" for headshots.
  A kill adds an orange ring of four arcs round the X (`scripts/kill_marker.gd`).
- **Crew level.** Above the health block: your crew's level (1-3) and its XP bar, and the other crew's level. At
  level 2 and 3 two perk cards come up above the abilities; the pick is for the whole crew (`scripts/perks/`).
- **Damage arc.** When you are hit, a red arc near the screen edge points at the shooter for 1 s, thicker for a heavier
  hit (`scripts/damage_arc.gd`).
- **Blocked shot.** A round that cover stops short of an enemy leaves a dust puff and a dull thud on the cover
  (`scripts/blocked_shot_fx.gd`). All three work online too.

## Accessibility

Pause menu, then **Accessibility**. Every row works with mouse, keyboard or a thumb, applies at once and is saved in
`user://settings.cfg` (section `[access]`, changed keys in `[keys]`; the keys and defaults are listed at the top of
`scripts/access/access_settings.gd`).

- **Diamond over enemies** (on): the enemy shape cue above. Off: the outline alone.
- **Team colours**: Default, Deuteranopia, Protanopia, Tritanopia, High contrast, with a preview. Each preset keeps the
  teams apart, and apart from every ground colour of every map, for that colour vision (`tests/run_all.sh --only access`
  checks the numbers). It changes outlines, markers, minimap, kill feed and flag badges on your screen only.
- **Show sounds** (off): a mark on a ring round the crosshair points to enemy gunfire (a wedge and three strokes) and
  enemy footsteps (two dots), only as far as each sound is really heard (wood about 21 m, grass 16, sand 11, stone 9,
  pistol 32, SMG 60: `scripts/access/sound_cues.gd`).
- **Reduced motion** (off; on in a browser that asks for reduced motion): no camera shake, no hit roll.
  **Camera shake** (100 %): less shake.
- **Volume** per bus: World, Weapons, UI, Ambience (and any bus added later); Master stays the pause menu's Volume.
- **Aim, Scoreboard, Order wheel**: Hold or Toggle. Toggle aim drops when you fall.
- **Keys**: click a row, press the new key or mouse button. A key another action has is swapped with it, and the line
  under the keys says so. Reset keys brings the game's own back. A second pause key (P) can move anywhere; in a
  browser Esc stays the browser's.

## Feel: flinch, footsteps, minimap, district sound, statistics

- **The round leaves the gun.** The crosshair finds what you aim at; the round flies there from your gun. Round a
  corner the camera can see an enemy your gun cannot: that shot hits the wall (`scripts/shot_line.gd`).
- **Hit flinch.** A hit bends the spine away from the shot for 0.15 s, more for a heavier hit; the hands stay on the
  gun. Your own view rolls a little when you are hit; the crosshair never moves. Numbers: `scripts/hit_flinch.gd`.
- **Footsteps.** Each step sounds as the foot lands in the run clip, on what is under it: sand, grass and earth,
  wood or stone (`scripts/surface_lookup.gd`; a map node can say `surface` in its metadata). Sounds:
  `tools/make_feel_sounds.py` writes `assets/audio/steps/` and `assets/audio/ambience/`.
- **Minimap.** Top left (below the pause button on touch): the map from above, flags with owner and progress, mates,
  your arrow, and an enemy for 2 s after it fires. Pause menu: Minimap on or off.
- **District sound.** The harbour round flag A, the hill wind at B, the village market round C, as loud as you are
  near each flag (`scripts/district_ambience.gd`; a flag can say `district` in its metadata).
- **Anonymous statistics.** Off: nothing is asked, stored or sent until `toon_front/telemetry/host` and
  `toon_front/telemetry/key` are set in `project.godot` (a PostHog-compatible host and its public project key; turn
  on "Discard client IP data" in that project). Then the game asks once (Yes / No, keys Y / N); the pause menu can
  change the answer. A random id is made only on a Yes. What is sent: `scripts/telemetry.gd`.
- **Link preview.** `tools/web_build.sh` ships `tools/web/share.jpg` (shoot it again: `tools/snapshot_feel.gd`,
  shot `share`) with the Open Graph tags in `export_presets.cfg` (`html/head_include`).

## Tuning

Numbers live in data files and in one constants block per subject. Change one, run the game, repeat.

| What | Where |
|---|---|
| A weapon: damage, rate, magazine, spread, the pause before an exact first round, recoil, kick, volume, tracer colour | `data/weapons/peashooter_smg.tres`, `data/weapons/pug_pistol.tres` (class `WeaponStats`) |
| A crew perk; the bots' pick order | `data/perks/<id>.tres` (class `PerkDef`), `data/perks/perk_table.tres`; XP, rubber band and timeout: `scripts/perks/team_levels.gd`. A change needs a new run of `tools/perks_gate.sh` (the `perks` suite checks the result on file) |
| Bot difficulty: range, view cone, reaction time, aim error, bursts, cover, flanking | `data/bots/easy.tres`, `normal.tres`, `hard.tres` (class `BotDifficulty`). The bot contract (GAME_DESIGN 9.1) holds them: first shot 0.28 s or more after a sighting, a view cone of 110-120 deg, ears no farther than 12 m (`tests/suites/bot_contract.gd`). `reference_duel.tres` is a frozen test sheet for `balance.gd`, never a tier |
| The scripted commander: how long an order stands, the size of a wave, the radii it reads the map with | constants at the top of `scripts/command/scripted_commander.gd` |
| What an order makes a bot do: follow distances, the hold range, help for a mate, the bandage on guard | constants at the top of `scripts/command/order_goal.gd` |
| Movement: speeds, acceleration, coyote time, jump buffer | constants at the top of `scripts/base_character.gd` |
| Camera: shoulder and aimed offsets, arm length, blend time, shake, landing dip | constants at the top of `scripts/camera_rig.gd` |
| Tickets, bleed, respawn delay | constants at the top of `scripts/game_manager.gd` |
| A character model: height, hit box proportions, gun mount, pistol offset, weapon hold (bone prefix, palm offset, hand roll), its own rifle | `data/skins/blue.tres`, `data/skins/red.tres`, `data/skins/robot.tres` (class `CharacterSkin`) |
| Where the hands sit on a gun | the `Hold/RightGrip` and `Hold/LeftGrip` markers (-Z = fingers, +Y = back of the hand): in `scenes/weapons/*.tscn` for the Kenney guns, inside the model for a skin's own rifle (`assets/weapons/*.glb`) |
| Light, sky, fog, glow, tonemap, sea colours | the map's light preset: `data/maps/light/noon.tres` (the Cove), `dusk.tres` (Lighthouse Point), `fog_morning.tres` (Fog Harbour) |
| A map's flags, camps, tickets, flank lanes, how often its commanders think (`commander_think`), ground colours | its data file: `data/maps/cove.tres`, `data/maps/lighthouse.tres`, `data/maps/fog_harbour.tres` (class `MapDef`) |
| Sea, ground and toon look | `shaders/sea.gdshader`, `shaders/ground.gdshader`, `shaders/toon.gdshader` (uniforms have defaults) |
| The mix | `data/audio/bus_layout.tres` (Master with a limiter, World, Weapons, UI, Ambience) |
| The synthesized sounds | `tools/make_game_sounds.py`, `tools/make_hit_sounds.py`: rerun, then copy the output into `assets/audio/` |

## Character skins

Each team has its own skin: `data/skins/blue.tres` for the Marines, `data/skins/red.tres` for the Smugglers
(`CharacterVisual.TEAM_SKIN_PATHS`). The Marines wear `assets/characters/marine/`, the Smugglers `assets/characters/smuggler/`; the Marines carry the carbine and the
Smugglers the blunderbuss (`smg_model_path`: a look only, the weapon's numbers are the same). A team whose model file is
not on disk wears the other team's model, and with no character model at all both teams wear the Kenney robot
(`data/skins/robot.tres`): it is never humans against robots.
Both team skins stand 1.80 m tall and carry the same hit box proportions, so a silhouette cannot change the balance.
A skin keeps the model's own textures; the team reads from the outline. A skinned model holds its gun with both hands
(`scripts/weapon_hold.gd`): the gun stays at the skin's `weapon_mount`, the arms are solved onto its grips. The suite
holds a model to that (palms within 1-2 cm of the grips in every move) when, standing in its idle stance, each palm can
reach each grip with the arm at most 97 % straight; a model that cannot is skipped with the measured reach. To check the fallbacks: `tests/run_all.sh --skin robot` (no character model) and
`tests/run_all.sh --skin marine` (everyone wears the model in `assets/characters/marine/`).

## Touch controls and aim assist

On a touch screen the game shows its thumb controls at the first touch (and hides them again when a real mouse
button is pressed). Left thumb: a move stick that starts where the thumb lands. Right thumb: drag anywhere to look;
FIRE keeps looking while it is held, so you fire and track with one thumb. AIM is a toggle. The other buttons:
JUMP, R (reload), 1/2 (swap weapon), + (bandage), B (blazing barrel), II (pause), and ORD on the left edge (squad
orders: press, drag toward a segment of the wheel, lift).
To try the layout on a desktop: set `TouchControls.force_on = true` before the match loads.

The aim assist works on touch only, never on the mouse. It never fires and never bends a bullet: you always press
FIRE, and the shot goes where the crosshair is. It has three parts:

- Friction: the look slows down while the crosshair is on an enemy you can see.
- Adhesion: while you move or look, the view follows part of that enemy's motion. With still thumbs it does nothing.
- Aim pull: one small turn toward the enemy when you press AIM.

### How to tune

Every number is in `data/aim_assist.tres` (class `AimAssistConfig`; each field's comment says what it feels like when
it is too high). Change one, play, repeat. In this order:

1. Look first, with the assist off (`for_touch = false`): `look_rad_per_mm` until a half-screen swipe is a quarter
   turn, then `slow_gain` (fine aim) and `fast_gain` (flicks).
2. Friction: `friction_hip`, `friction_ads` (lower = stronger). Stop before sweeping across an enemy feels like glue.
3. Adhesion: `adhesion_hip`, `adhesion_ads`, `adhesion_cap_deg_per_s`. Stop the moment strafing past an enemy turns
   your head: that is the point where players call it a cheat.
4. Aim pull: `pull_max_deg` and `pull_seconds`. You should never see it happen.
5. `window_deg` and `range_m` decide where all of it applies; `weapon_strength` scales it per weapon.

Layout: `fire_button_mm`, `button_mm`, `margin_mm`, `stick_radius_mm`. Performance on a phone: `touch_render_scale`
(1 = native 3D resolution; lower it after a measurement on the device).
`tests/run_all.sh --only touch_assist` checks the fingers, the layout and every rule of the assist.

## The maps

Three maps, played in turn: Smuggler's Cove, then Lighthouse Point (a rocky headland at dusk, smaller, for faster
fights), then Fog Harbour (a walled fort town at a river mouth on a misty morning: tight streets, a drawbridge
gatehouse, two river arms you wade through or cross by bridge). Play Again after a match moves on to the next map.
To start on one: `godot --path . -- map=lighthouse` or `map=fog_harbour` (or `map_id` in `user://settings.cfg`). Each map is a data file (`data/maps/<id>.tres`), a scene and a gate;
`tools/map_kit/README.md` is the recipe for the next one. `tests/run_all.sh --map lighthouse` plays the map suites
and the simulated matches on that map.

## The Cove and its terrain

Smuggler's Cove is 160 x 100 m. The inner 120 x 70 m (flags A, B, C, the hill, the bastion) is the old quay, at its
old coordinates. Around it: the marine harbour district in the west and the smuggler village in the east (the bases
stand there, at x = -70 and +70), a lane with dunes under the north cliff, and a beach lane in the south.

The ground is one mesh and one height-map collider, built at load by `scripts/terrain.gd` from one pure function,
`Terrain.height(x, z)`. Change the function and the look, the collision and the checks follow. The map script
(`scripts/smugglers_cove.gd`) stands every kit piece on that ground, tells the ground and sea shaders where the flags,
bases and shore are, and bakes the navmesh. West and east carry the same collision footprints; only the art differs.
Four plain boxes (group `placeholder`, `scenes/environment/placeholder_building.tscn`) stand where buildings are
still to be made. `tests/run_all.sh --only map_terrain` checks all of it.

## The world kit

`assets/kit/*.glb` are the scripted building blocks of the next map (crate, barrel, walls, hut, quay, pier, stalls ...).
Each has a wrapper scene in `scenes/kit/` with the same name: a `StaticBody3D` (`scripts/kit_piece.gd`) with simple
colliders around the model, which gets the toon look at load. A closed building (hut, lighthouse, bastion wall) also
carries its ground footprint, so a navigation bake cuts it out: place it under the map's `NavigationRegion3D`, or call
`KitPiece.register_footprints(map, region)` before the bake.
Lantern glass and lit windows glow: the kit's palette texture has a second row for them, and `KitPiece.palette_glow`
says how strongly (`toon.gdshader`'s `palette_glow`; it stays 0 on characters and weapons).

A hero prop (`assets/props/<name>/<name>.glb`, a textured mesh, not a palette piece) gets a wrapper in
`scenes/hero_props/<name>.tscn` with the same script: set `palette_glow` to 0 and `collider_from` to "Model Box" or
"Model Hull", and the collider is made from the mesh at load. The look corner has four `Slots` markers waiting for
them (boat, cannon, palm, rocks).

`scenes/dev/look_corner.tscn` is one 20 x 20 m harbour corner dressed with the kit under the game's own light: the
"look gate", made to be judged from screenshots before the big map is built. Open it in the editor (F6 shows the wide
view), or shoot its three cameras without a window on the desktop:

```bash
dbus-run-session -- mutter --headless --wayland --virtual-monitor 1280x720 --wayland-display corner-shots -- \
  sh -c 'env -u WAYLAND_DISPLAY godot --display-driver x11 --path . --script tools/snapshot_corner.gd -- out=/abs/dir'
```

It writes `corner_wide.png`, `corner_eye.png`, `corner_detail.png` and prints what each view costs to draw.

## Tests and tools

```bash
tests/run_all.sh --quick             # about 1 minute
tests/run_all.sh                     # full run, 2-4 minutes
tests/run_all.sh --only feel,match_flow
tests/run_all.sh --only kit_pieces   # the world kit's wrapper scenes, footprints and the look-gate corner
tests/run_all.sh --only commander    # squad orders, the wheel, and 12 matches of a commanded team against an uncommanded one
tests/run_all.sh --skin robot        # the same suite on the fallback skin (no character model)
tests/run_all.sh --skin marine       # the same suite with everyone in one model (a folder under assets/characters)
tools/check.sh                       # 5 s pre-flight: every script and scene loads
godot --path . --script tools/snapshot.gd -- out=/abs/dir tag=look   # screenshots + what a frame costs on this GPU
```

`GODOT=/path/to/godot` picks another binary. The runner prints one verdict plus DESIGN TARGETS and KNOWN ISSUES.

## Replays, the killcam and the clip factory

The match records itself (`scripts/replay/`): every unit 20 times a second plus every shot, hit, kill, respawn,
capture and ticket, into a 10 s ring that costs about 0.03 ms a frame. When you fall, the **killcam** replays the last
4 s from over your killer's shoulder ("Killed by Richter - Musketoon, 18 m"); any key or tap skips it, and it
is always over a second before you respawn. `godot --path . -- record=/abs/match.tfr` records the whole match to a file
(about 100 KB a minute).

The **clip factory** turns bot matches into ready-to-post clips (it makes files; posting is yours):

```bash
tools/clips/make_clips.sh 4 build/clips/run1 --top 6     # 4 bot matches -> the 6 best moments, 9:16 and 16:9
```

It finds multi-kills, headshot streaks, long shots, captures under fire, last stands, low-hp duels and close finishes,
renders each with Godot's Movie Maker under a headless mutter (a camera style per clip, a wide shot on a capture, slow
motion on the decisive kill, its sound slowed and an octave down with it), burns in a hook and an honest caption (the
heroes are named as bots), adds the end card, normalises to -14 LUFS and gates every clip (length 9-25 s, no black or
frozen stretch, sound, text inside the TikTok/Shorts safe zone, hero and victim on screen and not hidden behind a wall
or another unit at the kill, no unit near the lens filling more than 15 % of any frame, slow motion never with
full-speed sound). The camera keeps other units at least 1.2 m from the lens and out of the line to the hero (it rises,
swings round the hero, or moves in or out), never rests inside a wall, and never stands still: a slow sway round the
hero, a crane up over a fallen hero, a drift round the flag in the wide shot. Output: `<out>/clips/<id>_vertical.mp4` and `_landscape.mp4`, a `.json`
per clip (title, caption, hashtags, seed, match time, scores, style, gate result), `contact_sheet.png`, and `rejected/`.

No two clips look like one template (platforms count "minimal variation across videos" against a channel): each clip
gets a seeded mix of camera (over-the-shoulder follow, killer's-eye, low orbit, drone pull-back), hook (a number, a
question, the place, the outcome), caption phrasing, caption layout, position and colours (`tools/clips/clip_styles.gd`).
A batch never has two clips with the same map, moment kind and camera, and no hook or caption comes back within the
last 30 clips of the history file (`<out>/clip_history.json`, or `--history <file>` shared by every batch); a moment
that fails is passed over for the next one. The units are always named as bots. Gameplay footage needs no AI label;
the files carry honest metadata ("Replay of a simulated Toon Front match. All units are AI bots.").
`tests/run_all.sh --only replay` checks the recorder, the replay, the killcam, the highlight finder and the camera
(per style and frame shape: the kill framed, no unit crowding the lens, no wall to the hero, never still).
`tools/clips/slowmo_sound_check.sh` proves the slow-motion sound: a 1 kHz tone rendered at 0.5x measures 500 Hz.

## Not built

Commando and Gunner classes and vehicles (roadmap phase 2). Online play is built: `NET.md`.
The Claude commander (PRD 3.4): its order set and the scripted commander are built, the Claude one is not.

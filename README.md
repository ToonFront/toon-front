# Toon Front

A 5 v 5 third-person toon shooter by the sea. Two factions, the Marines and the Smugglers, fight for the flags of a
harbour map. Each spawn costs a ticket, and holding more flags than the other side drains its tickets. The first
side out of tickets loses. Bots fill every empty seat, so a match always has ten players.

Play it free in the browser, on desktop or phone: **https://toonfront.ai-ag.dk/**

The game is made with [Godot 4.3](https://godotengine.org/). The characters, props and hero vehicles are generated
meshes cleaned up in Blender; the buildings, cover and kit pieces are Blender Python scripts; the sounds are
synthesized by scripts in `tools/`. `docs/ASSETS.md` lists where every asset comes from.

## Run it

You need Godot **4.3 stable** (the standard build, not .NET) on your PATH as `godot`.

```bash
git clone <this repository> toon-front
cd toon-front
godot --headless --import --path .   # first time only: imports the models and sounds
godot --path .                       # play
godot --editor --path .              # or open the editor and press F5
```

If the first import stops with a crash, run it again: the glTF import sometimes fails on a cold cache.

### The private character files

Eight asset files are not in this repository: the two faction characters and their role bodies (they use the Mixamo
skeleton and Mixamo animation clips, which Adobe's terms allow inside a game but not as loose files) and the acting
clips of the story shorts. `data/private_assets.txt` lists them with their sha256. Without them the game still plays:

- every unit wears the robot fallback skin (Kenney, CC0), and the game prints one line that says so;
- the story shorts use the procedural gestures only;
- the tests that need the files print a `SKIP` line that names them; every other test runs as usual.

With read access to the private asset repository, `tools/fetch_assets.sh` puts them in place (`ASSETS_TOKEN` or your
own git credentials), then run the import again. `tools/fetch_assets.sh --check` says which files are installed.

Controls, game modes, the online play and the tuning files are in [PLAY.md](PLAY.md). The short version:

| Key | Action |
|---|---|
| W A S D, mouse | Move, look |
| Left / right mouse | Shoot / aim down sights |
| Space | Jump |
| R | Reload |
| 1 / 2 | Switch weapon |
| F / E / Q | Abilities (F is your role's tool) |
| G | Get on or off your team's mule cart |
| Esc | Pause menu and settings |

## Run the tests

The headless test suite is the gate for every change.

```bash
tools/check.sh                         # every script and scene loads; exit 0 = clean
tests/run_all.sh --quick               # the fast set of suites
tests/run_all.sh                       # every suite, with full-match simulations
tests/run_all.sh --only provenance     # one suite (names from tests/suites/)
GODOT=/path/to/godot tests/run_all.sh  # a Godot binary that is not on the PATH
```

`tests/run_all.sh` copies the project to a scratch folder, runs the suites in parallel (`-j N` sets the jobs) and
prints one verdict. Exit code 0 means all green; the `SKIPPED` list names each check that could not apply (for
example without the private character files) and why. Some timing suites (`perf`, `net_lag`) measure real time and can
fail on a busy machine; run them alone to check.

## Online play

The same project runs as the match server. `NET.md` describes the protocol, the rooms and how to start a local
server; `tools/server/` holds the container build. To test against a local server:

```bash
godot --headless --path . -- server port=9080   # the match server
godot --path . -- server_url=ws://127.0.0.1:9080 # a client that joins it
```

## Folders

| Folder | What is in it |
|---|---|
| `scenes/`, `scripts/` | the game |
| `data/` | tuning: weapons, roles, bots, maps, the commander lines |
| `assets/` | models, sounds and textures (`assets/PROVENANCE.csv` has a row per file) |
| `shaders/` | the toon look |
| `tests/` | the headless suites and the runner |
| `tools/` | asset scripts (Blender Python, sound synthesis), the web build, the map kit |
| `docs/` | the asset list |

Design documents are private; code comments cite them by section.

## Links

- Play: https://toonfront.ai-ag.dk/
- The about, privacy, terms and contact pages: `tools/web/about.html` and `tools/web/legal/` (the web build
  publishes them with the site)

## Licence

- **Code, tools and tests:** MIT, see [LICENSE](LICENSE). This covers the GDScript, the shaders, the Python and shell
  tools and the test suites.
- **Art, sound and voices:** all rights reserved, see [ASSETS_LICENSE.md](ASSETS_LICENSE.md). The models, textures,
  sounds and voice lines under `assets/` are here so the game runs from a clone; they are not licensed for reuse.
- **Exceptions:** the Kenney models (`assets/models/`) are CC0. [docs/ASSETS.md](docs/ASSETS.md) lists the source and
  licence of every asset folder.

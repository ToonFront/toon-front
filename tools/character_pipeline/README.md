---
id: 202611-toon-front-character-pipeline
title: "Toon Front: character pipeline - concept image to rigged GLB"
type: note
domain: personal
tags: [godot, game, fun-project, blender, image-to-3d, asset-pipeline]
status: active
created: '2026-11-15'
updated: '2026-11-15'
source: ''
related: []
parent: ''
---

# Character pipeline: concept image to rigged GLB

One command turns an A-pose concept image into a skinned, animated character for the game.
Proven end to end on 2026-11-15: the soldier (local rig first, then Mixamo), then the two team characters in
`assets/characters/marine/` and `assets/characters/smuggler/`, and four hero props in `assets/props/`.

```bash
tools/character_pipeline/build.sh <a-pose image> <name> [target_tris=20000]
# -> assets/characters/<name>/<name>.glb
#    local rig:  clips idle, walk, jump
#    Mixamo rig: clips idle, walk, back, strafe_l, strafe_r, jump, death   (two-handed rifle stance)

tools/character_pipeline/build_prop.sh <concept image> <name> <height_m> [target_tris=3000] [texture=1024]
# -> assets/props/<name>/<name>.glb   (static, one mesh, baked colour + normal map, origin at the base centre)
```

Needs `blender` (its Python must be 3.13) and `uv` on PATH. The venv and `build/` are local and ignored.

## Stages

| # | Script | Does | Runs |
|---|---|---|---|
| 1 | `gen_mesh.py` | cuts the figure from a plain background locally, then image -> textured mesh with Microsoft TRELLIS.2: on Modal (`modal_trellis.py`, the default) or the public demo (`MESH_BACKEND=hf`) | network; Modal credits or the free quota |
| 2 | `solidify.py` | layered raw mesh -> one watertight outer skin without tunnels (the closing grows until the genus is 0; a loop that is part of the shape gets a small plug) | local, seconds |
| 3 | `clean_mesh.py` | decimate the skin, xatlas unwrap, bake colour + normal map from the raw mesh; writes `clean.glb` and `clean_mixamo.obj` | Blender, seconds |
| 4a | `rig_local.py` | joints from the silhouette, bone-heat weights, three procedural clips | Blender, seconds |
| 4b | `merge_mixamo.py` | Mixamo skeleton + weights moved onto the textured mesh by position, clips renamed and brought to metres, forward travel removed from the loops | Blender, 3 s |

`build.sh` takes 4b when `build/<name>/mixamo/character.fbx` exists, else 4a. `inspect_glb.py` renders a
four-view contact sheet of any GLB. `build_prop.sh` runs stages 1-3 only; the collider belongs to the prop's
wrapper scene in Godot (`scenes/hero_props/`). A boat needs `FLOOR_M=0.38`: the mesh model puts the inside
floor a few centimetres above the keel, so the sea would stand inside a boat afloat; `raise_floor.py` lifts it.
Ask the concept for light wood: the mesh model darkens brown.

## Mesh on Modal

```bash
modal run tools/character_pipeline/modal_trellis.py --image build/<name>/<stem>_prep.png --out build/<name>/raw.glb \
    [--model auto|trellis1|trellis2] [--seed 0] [--faces 250000] [--texture 2048]
```

`build.sh` calls this for you. Run it by hand to try another seed.

- Input is the matted prep image from `gen_mesh.py` (square, premultiplied on black). The background is cut
  locally; no matting service is called.
- `trellis2` = TRELLIS.2-4B on an RTX-PRO-6000 (its prebuilt wheels hold kernels for that card only). Measured on
  2026-11-15: 76-126 GPU-seconds, about 0.07-0.12 USD a mesh; about 70 s of that is the model load.
- `trellis1` = TRELLIS-image-large on an L4: 188 GPU-seconds, about 0.07 USD, visibly softer shapes.
- `auto` takes `trellis2` when the DINOv3 weights are in the Volume `toon-front-trellis-weights`. DINOv3 is a
  gated model: the design owner accepted its licence on Hugging Face, and the weights went from his own cache into the
  Volume with `modal volume put` (the two commands are in the script's docstring). No mirror, no token on Modal.
- Ephemeral `modal run` only: nothing is deployed, scheduled or served. Every version is pinned in the docstring.
- Exact spend: `modal billing report --for today -r h --json`, filtered on `toon-front-trellis`.
- Every `modal run` of the file builds both images when the file changed, and `--out` overwrites without
  asking. One runner at a time.

## The Mixamo step (by hand or through the Chrome extension, about 3 minutes)

1. Run `build.sh` once. Upload `build/<name>/clean_mixamo.obj` on mixamo.com (Upload Character).
2. Place the five markers (chin, wrists, elbows, knees, groin), keep "Use Symmetry", start the auto-rig.
   Every marker must lie on the body. The groin marker is the trap: put it on the hips just above the point
   where the legs split, never in the gap between them.
3. Download the character (FBX Binary, T-pose) as `build/<name>/mixamo/character.fbx`.
4. Download the "Lite Rifle Pack" (FBX, 30 fps) and unzip it into `build/<name>/mixamo/clips/`. Download
   "Falling Idle" as `clips/jump.fbx`. `merge_mixamo.py` `CLIPS` maps file names to game clip names.
5. Run `build.sh` again. `build/<name>/clean.glb` is kept: the rig belongs to exactly that mesh.

Raw Mixamo files stay in `build/` (ignored). Only the merged GLB is committed.

Licence (Adobe's Mixamo FAQ, read 2026-11-15): the auto-rigger and animations are free for commercial and
non-commercial projects, video games included. Not allowed: handing out the raw character or animation files
as a product (asset packs, templates). This repository is private. Never publish the GLBs as an asset pack.

`merge_mixamo.py` also closes every looping clip, in two steps:

- A download can lose the closing key of a loop (the marine's "run forward": 210 of 220 curves stopped one frame
  early). The script puts the first key back at the end; for the hips it adds one more frame of travel.
- What is left (Mixamo's "run right" ends 9.4 degrees off at the right thigh) is eased in over the last third
  of the clip. Not over the whole clip, and never as a replacement for a missing key: both bend real poses, and
  the second pushed a foot 5.7 cm through the floor.

## The input image decides the result

- Full body, A-pose (arms about 45 degrees out), legs apart, empty hands, facing the camera.
- Plain background, flat light, no cast shadow. The texture keeps whatever light is in the image.
- A weapon or prop in the hands fuses into the body. Make it a separate asset.
- A run pose or a single arm across the body cannot be rigged.
- Arms long enough for a rifle: wrists at hip level. `merge_mixamo.py` prints the reach (`MERGE reach:`).

## Limits

- Stage 1 on Modal costs credits: about 0.10 USD a mesh (see "Mesh on Modal"). The free route
  (`MESH_BACKEND=hf`) uses the Hugging Face ZeroGPU quota. Anonymous: about two minutes a day for one IP address,
  one character takes about one minute. On 2026-11-15 the demo also refused a logged-in free account through
  the API ("0s left"). A `build/<name>/raw.glb` that exists is reused, from any source.
- The local rig's joint finder failed on the smuggler's baggy silhouette. `build.sh` names the Mixamo step first.
- The local rig's clips are procedural placeholders and its arms are too short for a two-handed hold.
- The joint finder of the local rig assumes a humanoid in A-pose.
- TRELLIS.2 darkened the soldier's brown boots and gloves to near black.
- Hands are mittens: the solidify step closes the gaps between fingers.

## Why the stages are what they are

Each one replaced a route that failed on the soldier:

- Decimating the raw mesh smears the texture. Its atlas has thousands of charts, and a collapse across a
  welded seam blends unrelated charts.
- Blender's voxel remesh skins both sides of every layered shell and joins them at each gap. Measured
  genus about 1,100. No unwrapper can chart that: Smart UV gave 3,300 charts, xatlas 2,900.
- `solidify.py` (voxelise, close, flood-fill, marching cubes) gave genus 1 and 325 charts.
- Bone-heat weighting fails on a mesh that is split at UV seams. `rig_local.py` imports welded.
- Mixamo's auto-rigger refused the textured FBX of the mesh four times ("Unknown error while generating
  motion") and rigged the bare welded OBJ of the same mesh at the first try. So Mixamo gets geometry only, and
  the weights come back by vertex position (worst distance 0.00 mm).
- The same error has two more measured causes. A marker beside the body: the smuggler failed twice with the
  groin marker in the leg gap and rigged at once with the marker 16 pixels higher (the page then also says
  "Please place all markers on the character"). A hollow mesh: the marine failed three times at genus 4 with a
  cavity inside and rigged at once at genus 0 (the marker positions of those tries were not recorded, so this
  cause is less certain). The tunnel plug in `solidify.py` (the smuggler's bandana knot) is tidiness: that mesh
  failed with and without it while the marker was wrong.
- Mixamo's rig gives the same mesh longer, better placed arms than the local rig: shoulder-to-wrist 0.50 m
  against 0.41 m, shoulder joints 0.39 m apart against 0.62 m.
- The pack's run clips travel 1.97 m per loop. The game moves the body, so `merge_mixamo.py` removes the travel.

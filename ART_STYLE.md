---
id: 202611-toon-front-art-style
title: "Toon Front: art style sheet"
type: note
domain: personal
tags: [godot, game, fun-project, art-direction, asset-pipeline]
status: active
created: '2026-11-15'
updated: '2026-11-22'
source: ''
related: [202611-toon-front-character-pipeline]
parent: ''
---

# Toon Front: art style sheet

One page. Every concept prompt, kit script and shader change must agree with it.

## The look in one line

A sunny smugglers' cove from a Saturday-morning cartoon: chunky shapes, hand-painted colour, two bands of light,
a team-coloured outline on characters only.

## Factions

| | Blue: Marines | Red: Smugglers |
|---|---|---|
| Read at 30 m | helmet, straight trousers, grey chest rig | bandana, baggy trousers, yellow sash |
| Main colours | navy `24427a`, light navy `4f74b8`, steel `8a9099` | dark red `9e2f2a`, ochre `c99a2e`, off-white `e6dcc6` |
| Long gun | carbine: boxy, navy on dark metal | blunderbuss: wood, iron, brass bell |
| District | west harbour: stone quay, crates, flagpoles | east village: timber huts, nets, barrels |

The hit boxes and the height (1.80 m) are the same for both. Only the silhouette and colour differ.

## Characters

- About 6 heads tall. Wrists at hip level, fingertips just above the knee. The arms must reach a rifle fore-end.
- Thick gloves or bare hands with the fingers together. The mesh step closes the gaps between fingers.
- Tight clothes. No coat tails, capes or cloth between the legs: the mesh step fuses them to the body.
- Concept image: strict front A-pose, empty hands, plain light-grey background, flat light, no cast shadow.
- Boots and gloves one step lighter than wanted: the mesh model darkens brown to near black.
- 12k triangles, one 2048 colour map and one normal map, Mixamo skeleton, clips `idle walk back strafe_l strafe_r jump death`.

## World

- Shapes: thick walls, bevelled edges, slightly oversized props. Nothing thinner than 5 cm: thin parts vanish at range.
- Materials: plaster, sandstone, weathered planks, terracotta roof tile, rope, canvas, sand, grass, sea.
- Colour: warm ground (sand `d9c08a`, sandstone `c9b38a`, plank `8a6a45`), cool sea and shadow, faction colour only on
  flags, awnings and painted trim. Saturation is high on small accents and low on large surfaces.
- Textures: hand-painted, tileable, flat lit, no baked shadow from a light direction. Ambient occlusion in creases is baked in.
- Scripted kit parts are flat-colour solids (see `tools/world_kit/kit.py` `PALETTE`). Hero props come from the image-to-mesh pipeline.
- Collision is mirrored west and east. The art on the two sides is different.

## Light and render rules

- One sun, two toon bands plus a soft fill, a rim light on characters. No SSAO, SSR, SDFGI or volumetric fog.
- Outline: characters only. World props get contact shade at the ground, not an outline.
- Budgets at 720p on the development laptop: GPU 6 ms, 1,500 draw calls, 900k triangles in view.

## Concept prompt skeleton (Gemini)

Character: "character design reference for a 3D game model, stylised toon `<who>`, full body, strict front A-pose,
arms 45 degrees out, about 6 heads tall, wrists at hip level, empty open hands, `<outfit>`, tight clothes, no coat,
clean hand-painted toon, chunky simple shapes, completely flat lighting, plain light grey background, no text".

Prop: "single game prop, `<what>`, chunky hand-painted toon style, three-quarter view from slightly above, the whole
object in frame with margin, no thin ropes or loose parts, completely flat lighting, plain light grey background,
no ground shadow, no text".

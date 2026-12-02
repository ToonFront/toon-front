# Toon Front: asset licence

Copyright (c) 2026 AI-AG. All rights reserved, except where this file names another licence.

The code, tools and tests of this repository are under the MIT licence in [LICENSE](LICENSE). That licence does
**not** cover the files this page names. They are in the repository so that the game runs from a clone. You may look
at them and run the game with them; you may not copy, change, publish or use them in another work.

## What this covers

- Every file under `assets/`: the models (`.glb`), textures and images (`.png`, `.jpg`), sounds and music (`.ogg`,
  `.wav`), the voice lines of the commanders and the announcer (`assets/audio/commander/`), and the animation
  libraries (`.res`).
- The link-preview picture of the web build, `tools/web/share.jpg`.

## Exceptions

- **Kenney (CC0 1.0).** `assets/models/character.glb` (the robot fallback character, from the Kenney Starter Kit 3D
  Platformer) and `assets/models/blaster.glb`, `assets/models/blaster-repeater.glb` and
  `assets/models/Textures/colormap.png` (from the Kenney Starter Kit FPS) are byte-identical to the files in those
  packs, which Kenney publishes under CC0 1.0 (public domain). You may use them under CC0.
- **Fonts.** The in-game HUD uses Comfortaa Bold (`assets/fonts/Comfortaa-Bold.otf`, Copyright 2011 The Comfortaa
  Project Authors), under the SIL Open Font License 1.1; the full licence text is in `assets/fonts/OFL-Comfortaa.txt`.
  Other game text uses the default font built into the Godot engine, under the engine's own licence; the web pages
  use the system font stack.
- **Third-party code** that a build downloads (the webrtc-native GDExtension, by `tools/fetch_webrtc.sh`) stays under
  its own licence and is not part of this repository.

## Not in this repository

The files listed in `data/private_assets.txt` (the faction characters on the Mixamo skeleton and the acting clips)
are kept in a private repository; see the README. They are under the same terms as above and, for the skeleton and
the clips, under Adobe's Mixamo terms.

[docs/ASSETS.md](docs/ASSETS.md) lists the source of every asset folder, and `assets/PROVENANCE.csv` has a row for
each file.

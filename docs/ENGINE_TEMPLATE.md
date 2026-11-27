---
id: 202611-toon-front-engine-template
title: "Toon Front web export template: Godot 4.3-stable plus three upstream audio fixes"
type: note
domain: personal
tags: [godot, game, fun-project, web]
status: active
created: '2026-11-25'
updated: '2026-11-25'
source: ''
related: [202611-toon-front-net]
parent: ''
---

# The web export template

The web build (`tools/web_build.sh`) exports with a custom Godot 4.3 web template, not the stock one. The game, the
editor, the desktop builds and every test suite stay on the stock 4.3-stable binary. Only the web template differs.

## Why

The stock 4.3-stable web template leaks every sound it plays as a Web Audio sample (feature mobile, 2026-11-25).
`AudioStreamPlayer(3D)::play` calls `start_playback_stream` and `start_sample_playback`. The first puts an
`AudioStreamPlaybackListNode` in `AudioServer::playback_list`. The mixer skips sample nodes before any state change,
and `stop_playback_stream` returns early for samples. So no node is deleted, and each play leaks the node, its
`AudioStreamPlayback` and its `AudioSamplePlayback`. On an emulated phone this was OBJECT_COUNT +14/s and a wasm heap
growth from 120.6 to 173.7 MB between 60 s and 180 s of a match. At that rate a 10-minute match passes the ~256 MB
that Android Chrome can grow wasm memory to.

Upstream fixed it after 4.3-stable. There is no 4.3.x release with the fix, and an engine bump is out of scope
(2026-11-25).

## What is in it

The tree: tag `4.3-stable` (77dcf97d82cbfe4e4615475fa52ca03da645dbd8) plus three upstream commits, in this order.
`git log` of the build tree:

```
3a4a1e7 2025-03-10 Fix AudioServer missing deletes.
adab086 2024-09-04 Fix leak when using audio samples instead of streams
f381030 2024-07-26 AudioServer: Fix code style issues
77dcf97 2024-08-15 Bump version to 4.3-stable \o/
```

1. `f11f9e3b7f` "AudioServer: Fix code style issues". Applies cleanly. It changes no behaviour: `std::copy` becomes
   plain loops, and the atomic `bus_details` gets explicit `.load()`/`.store()`. `d3ddce6` needs its context.
2. `d3ddce6b88` "Fix leak when using audio samples instead of streams" (the leak fix). Every hunk applies cleanly
   after 1, except one hunk in `servers/audio/audio_stream.h`. 4.3-stable lacks one context line there
   (`float pitch_scale = 1.0;`, added by 219ddde30c, which this template leaves out). That hunk was applied with
   `git apply -C1`. The commit keeps the upstream author and date.
3. `28a696979d` "Fix AudioServer missing deletes." Applies cleanly (two error paths free what they allocated).

### Proof that the applied code is upstream's, byte for byte

- Commit 2: the `+`/`-` lines of `git diff f381030 adab086` equal the `+`/`-` lines of the upstream d3ddce6 patch
  (71 lines, `diff` empty).
- The header hunk equals the same hunk in `0b815cbb99`, the maintainers' own backport of d3ddce6 to the 4.3 branch.
  `diff` of the two hunks' `+`/`-` lines is empty. The one added line, as bytes:
  `+\tRef<AudioStreamPlayback> stream_playback;\n`. In the built tree it sits right after `Ref<AudioStream> stream;`
  in `class AudioSamplePlayback`, as in 0b815cbb99.
- Commit 3: the `+`/`-` lines equal the upstream 28a696979d patch.

The patch files are fetched with `gh api -H "Accept: application/vnd.github.v3.patch" repos/godotengine/godot/commits/<sha>`.

## Toolchain

- Emscripten 3.1.64 (emsdk tag 3.1.64). The 4.3 docs ask for "3.1.39+". The official 4.3 build container
  (godotengine/build-containers, branch 4.3, `Dockerfile.web`) uses 3.1.64, so the compiler is the stock template's.
- SCons 4.8.1, run from a clone of github.com/SCons/scons (tag 4.8.1), with no pip install.
- Everything is under `~/godot-engine/`: `godot-4.3/` (shallow clone of the tag plus the three commits),
  `emsdk/`, `scons/`, `templates/`, `build_template.sh`.

## Build command

From a working tree, through the slot gate (8 GB cap):

```
~/godot-engine/build_template.sh
```

which runs, inside `~/godot-engine/godot-4.3`:

```
source ~/godot-engine/emsdk/emsdk_env.sh
python3 ~/godot-engine/scons/scripts/scons.py platform=web target=template_release threads=no production=yes -j 6
cp bin/godot.web.template_release.wasm32.nothreads.zip ~/godot-engine/templates/web_nothreads_release.zip
```

`production=yes` gives full LTO on the web, as the official templates have. `threads=no` matches the export preset
(`variant/thread_support=false`). On this machine the compile of the 1708 objects took
11 min 51 s. The full-LTO wasm link needs more than 8 GB of RAM: at the slot gate's default cap of 8G it was
OOM-killed. Run the link (and so any full build) with a 16G cap, and only when `free -g` shows at least 24 GB
available (2026-11-25):

```
TF_MEM=16G ~/godot-engine/build_template.sh
```

With the objects cached, that link took 8 min 45 s. Every other run stays at the default 8G.

## The pin

`web_nothreads_release.zip` sha256: `a095219eb32817724d55b680d739b0b65fd6a42f75c93539ec3f4dc9b8280a4f` (8,168,786 bytes)

`export_presets.cfg` names the file in `custom_template/release`. `tools/web_build.sh` stops before the export when
the file is missing or its sha256 differs from `TEMPLATE_SHA256`. A rebuild from this page should give the same
bytes. If it does not, check the toolchain versions before you change the pin.

## Rebuild from nothing

```
mkdir -p ~/godot-engine && cd ~/godot-engine
git clone --depth 1 --branch 4.3-stable https://github.com/godotengine/godot.git godot-4.3
git clone --depth 1 --branch 3.1.64 https://github.com/emscripten-core/emsdk.git emsdk
(cd emsdk && ./emsdk install 3.1.64 && ./emsdk activate 3.1.64)
git clone --depth 1 --branch 4.8.1 https://github.com/SCons/scons.git scons
cd godot-4.3
for c in f11f9e3b7f d3ddce6b88 28a696979d; do
  gh api -H "Accept: application/vnd.github.v3.patch" repos/godotengine/godot/commits/$c > ../$c.patch
done
git am ../f11f9e3b7f.patch
git apply -C1 --index ../d3ddce6b88.patch
git commit --author="$(sed -n 's/^From: //p' ../d3ddce6b88.patch | head -1)" --date="$(sed -n 's/^Date: //p' ../d3ddce6b88.patch | head -1)" \
  -m "Fix leak when using audio samples instead of streams" -m "(cherry picked from commit d3ddce6b8836bd6c39dc6ebc2a30102041953599; header hunk applied with git apply -C1)"
git am ../28a696979d.patch
```

Then run the build command above.

## When this can go

Drop the custom template when the project moves to an engine release that has d3ddce6 (4.4 and later have it).
Clear `custom_template/release` and remove the pin in `tools/web_build.sh` in the same change.

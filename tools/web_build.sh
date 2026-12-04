#!/usr/bin/env bash
# Web build for toonfront.ai-ag.dk: single-threaded Godot 4.3 web export (preset "Web") into build_web/.
# usage: TF_GATE_L=1 tools/web_build.sh   then, to publish: (cd build_web && vercel deploy --prod)
# Needs the custom 4.3 web template (docs/ENGINE_TEMPLATE.md): the preset's custom_template/release, pinned by sha256.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
godot="${GODOT:-godot}"
# The web template is 4.3-stable plus three upstream audio fixes (feature mobile, 2026-11-25): the stock one leaks every
# sample play (OBJECT_COUNT +14/s, the wasm heap +0.3 MB/s on a phone). Refuse to build with any other file.
TEMPLATE_SHA256=a095219eb32817724d55b680d739b0b65fd6a42f75c93539ec3f4dc9b8280a4f
tpl=$(sed -n 's/^custom_template\/release="\(.*\)"$/\1/p' export_presets.cfg | head -1)
[ -n "$tpl" ] && [ -f "$tpl" ] || { echo "web_build.sh: the custom web template is missing (export_presets.cfg custom_template/release=\"$tpl\"). Build it as docs/ENGINE_TEMPLATE.md says." >&2; exit 1; }
sha=$(sha256sum "$tpl" | cut -d' ' -f1)
[ "$sha" = "$TEMPLATE_SHA256" ] || { echo "web_build.sh: the web template $tpl has sha256 $sha, pinned $TEMPLATE_SHA256: not the template docs/ENGINE_TEMPLATE.md describes. Rebuild it from there." >&2; exit 1; }
# Gate L (GAME_DESIGN 0, M0.5): the about page and the legal pages go live only with TF_GATE_L=1, and only when
# scripts/front/front_config.gd says GATE_L := true too (the game links them then): checked before anything is built
grep -q '^const GATE_L := true' scripts/front/front_config.gd && game_l=1 || game_l=0
[ "${TF_GATE_L:-0}" = "$game_l" ] || { echo "web_build.sh: TF_GATE_L=${TF_GATE_L:-0} but FrontConfig.GATE_L says $game_l: the site and the game must agree on the legal pages" >&2; exit 1; }
rm -rf build_web && mkdir build_web
# The webrtc-native extension (tools/fetch_webrtc.sh) is for native builds: the browser has WebRTC. Godot 4.3 exports
# .godot/extension_list.cfg as it is, so the page would try to load the extension: hide it for the export.
if [ -d addons/webrtc_native ]; then
  mv addons/webrtc_native .webrtc_native.aside
  trap 'mv .webrtc_native.aside addons/webrtc_native && "$godot" --headless --import >/dev/null 2>&1 || true' EXIT
fi
"$godot" --headless --import >/dev/null 2>&1 || true
# Web-only texture sizes. The export runs from a copy of the project (reflinked where the disk can, so it is instant)
# whose .import files carry smaller limits; the working tree and the desktop keep the full textures. Normal maps are
# 9 of the pack's 14.5 MB of textures. A prop's 1024 normal map shows its top mip only within a couple of metres, and
# the banded toon light keeps the same bumps from a 512 one; characters go from 2048 to 1024 (a figure on a 768-high
# screen never covers 1024 texels). Measured: the pack 24.85 -> 18.8 MB. (build/.gdignore keeps Godot out of the copy.)
stage="$PWD/build/web_stage"
rm -rf "$stage" && mkdir -p "$stage" && touch build/.gdignore
for f in $(ls -A | grep -vxE 'build|build_web|\.git|node_modules|\.webrtc_native\.aside'); do cp -a --reflink=auto "$f" "$stage/"; done
while IFS=: read -r pattern limit; do
  find "$stage/assets" -path "$stage/$pattern.import" -exec sed -i "s/^process\/size_limit=.*/process\/size_limit=$limit/" {} +
done <<'LIMITS'
assets/props/*_clean_normal.*:512
assets/characters/*_clean_normal.*:512
assets/characters/*_clean_albedo.*:1024
assets/weapons/hero/*_clean_normal.*:512
assets/weapons/hero/*_clean_albedo.*:512
assets/vehicles/hero/*_clean_normal.*:512
assets/vehicles/hero/*_clean_albedo.*:512
LIMITS
# Feature webbudget (2026-11-24): body normal maps at 512. The own figure at 3 m and 1080p
# (tools/web/look_body_tex.gd, numbers by tools/web/look_compare.py): a body normal map at 512 changes 0.9-1.0 % of the
# figure by 8 levels or more, the albedo at 768 1.8-3.1 % (so the albedo keeps 1024); a body is 0.15 MB smaller served.
# The banded toon light keeps the bumps of a smaller normal map; the colour carries the detail.
# Held-gun normal maps stay at 512: at 256 they change 1.5-5 % of the gun's pixels on every view (the held gun is the
# object nearest the camera all match).
# No VRAM-compressed texture while the export ships no ETC2 (feature webbudget): an ARM Chromebook has no S3TC, and Godot
# 4.3 then finds no file for it and the texture fails to load. tests/suites/web_packs.gd holds the same rule.
vram=$(grep -rlx --include='*.import' 'compress/mode=2' "$stage/assets" "$stage/scenes" "$stage/data" || true)
[ -z "$vram" ] || ! grep -qx 'vram_texture_compression/for_mobile=false' export_presets.cfg || { echo "web_build.sh: VRAM textures without ETC2 (for_mobile=false): $vram" >&2; exit 1; }
# No shadow meshes in the web pack (feature intfix4): a shadow mesh is the same positions, vertex-merged, for the depth
# pass only; without it the pass draws the mesh itself, so every shadow is the same. Desktop keeps them.
find "$stage/assets" -name '*.glb.import' -exec sed -i 's/^meshes\/create_shadow_meshes=true/meshes\/create_shadow_meshes=false/' {} +
# The characters' clips stay uncompressed (feature webbudget): Godot 4.3's animation compression moved bones by up to
# 450 mm against the plain clips (30 of 34 clips over 2 mm; tools/web/anim_dump.gd + anim_compare.py), for 0.36 MB.
# Imported scenes go into the web packs uncompressed (feature webbudget). The editor saves each .scn as RSCC, zstd in 4 KB
# blocks, which the packs' Brotli 11 cannot shrink further; stored plain, Brotli 11 over the whole pack gets the meshes
# and clips smaller than the zstd blocks did (measured on the match pack: see tools/web/packs.json budgets_mb._measured).
# The setting is the stage's own (an editor settings file under XDG_CONFIG_HOME): the working tree, the editor and the
# desktop build keep theirs. Every scene is imported again into the stage; the build fails if one is still RSCC.
cfg="$PWD/build/web_config" && mkdir -p "$cfg/godot"
printf '[gd_resource type="EditorSettings" format=3]\n\n[resource]\nfilesystem/on_save/compress_binary_resources = false\n' >"$cfg/godot/editor_settings-4.3.tres"
find "$stage/.godot/imported" -name '*.scn' -delete
XDG_CONFIG_HOME="$cfg" "$godot" --headless --import --path "$stage" >/dev/null 2>&1 || true
scenes=0 && packed=0
for f in "$stage"/.godot/imported/*.scn; do scenes=$((scenes + 1)); [ "$(head -c 4 "$f")" = RSCC ] && packed=$((packed + 1)); done
echo "web_build.sh: imported scenes in the stage: $scenes, stored zstd-compressed (RSCC): $packed"
[ "$scenes" -gt 0 ] && [ "$packed" = 0 ] || { echo "web_build.sh: the stage import compressed $packed of $scenes scenes (is the editor settings file name still editor_settings-4.3.tres?)" >&2; exit 1; }
XDG_CONFIG_HOME="$cfg" "$godot" --headless --path "$stage" --export-release Web "$PWD/build_web/index.html"
# The web runtime copies a sound on every play and resume (feature mobile: 979 MB on an emulated phone): patch it
node tools/web/patch_audio.mjs build_web/index.js
# Its WebGL glue pads every GL id table up to one shared, never-reused counter (feature mobile: the JS heap and the
# renderer grew for the whole match): reuse freed ids instead
node tools/web/patch_gl.mjs build_web/index.js
# The packs (feature webload): which pack each file goes in, tools/web/packs.json applied to the stage's dependency graph
"$godot" --headless --path "$stage" --script res://tools/web/packs_plan.gd -- out="$PWD/build/packs_plan.json"
rm -rf "$stage"
[ -s build_web/index.pck ] && [ -s build_web/index.wasm ] || { echo "web_build.sh: export made no index.pck / index.wasm" >&2; exit 1; }
# Cut index.pck into the boot pack and the content packs a match downloads before it starts (MatchLoader), then play
# a match on every map from them, headless: a file in the wrong pack fails the build here, not in a player's browser
node tools/web/packs_split.mjs --dir build_web --plan build/packs_plan.json
# Every material's shader parameters are in the packs (lane breakable, 2026-12-03): the headless export cannot parse a
# shader with a global uniform, and a binary conversion then drops its materials' parameters (white props). project.godot
# keeps scenes as text (editor/export/convert_text_resources_to_binary=false); this fails the build if one is lost again.
python3 tools/web/shader_params_check.py build_web . || { echo "web_build.sh: the export lost shader parameters (tools/web/shader_params_check.py)" >&2; exit 1; }
# It runs from an empty folder: res:// falls back to the working folder for a file no pack has, so from the project root
# a file missing from every pack would load from the source tree and pass. The headless renderer's 'Parameter "m" is
# null' (mesh_get_surface_count) shows in every headless match, packs or not: it is not a missing file; nor is "N
# resources still in use at exit" (an audio playback the audio thread had not dropped yet; tools/check.sh and
# tests/lib/net_case.gd treat it as the same noise). Nor is "RID allocations of type ...DummyShader... were leaked at exit":
# the own view keeps its runtime shaders (OwnView.own_shader) for the whole run, and the dummy renderer quits before
# they are freed; a browser never quits that way (2026-11-25; backlog: find what holds them to exit).
# A file no pack has shows as an ERROR line ("Resource file not found", "Failed loading resource").
root="$PWD" && mkdir -p build/packs_run
# Twice: as a desktop, then as a phone (phone=1: the packs' half-texture twins, tools/web/phone_tex.mjs)
for as in desktop phone; do
if [ $as = phone ]; then log=build/packs_check_phone.log; flag=phone=1; else log=build/packs_check.log; flag=; fi
(cd build/packs_run && "$godot" --headless --main-pack "$root/build_web/index.pck" --script "$root/tools/web/packs_check.gd" -- dir="$root/build_web" cache="$root/build/packs_cache" $flag) >"$log" 2>&1 \
  && grep -qx 'packs_check: all passed' "$log" \
  && ! grep -E '^(ERROR|SCRIPT ERROR)|Failed loading' "$log" | grep -vF 'Parameter "m" is null.' | grep -vE "RID allocations of type '[A-Za-z0-9]*DummyShader[A-Za-z0-9]*' were leaked at exit" | grep -qvF 'resources still in use at exit' \
  || { grep -E '^FAIL|ERROR|Failed loading|^packs_check:|double free' "$log" | grep -vF 'Parameter "m" is null.' | head -n 20 >&2; echo "web_build.sh: the split build does not load a match on every map as a $as ($log)" >&2; exit 1; }
done
# Godot 4.3 lists index.worker.js in the service worker's precache even for a single-threaded export, which makes
# no such file; one 404 in cache.addAll() fails the whole install, so the PWA never gets its offline worker.
for f in $(grep -oE '"index\.[a-z.]+"' build_web/index.service.worker.js | tr -d '"' | sort -u); do
  [ -e "build_web/$f" ] || sed -i "s/\"$f\",\?//g; s/,\]/]/g" build_web/index.service.worker.js
done
# The installed app (PWA) opens ./index.html with no query, so it plays on the project setting's server (gate L, item E)
grep -qE '"start_url": ?"\./index\.html"' build_web/index.manifest.json || { echo "web_build.sh: the PWA manifest's start_url is not ./index.html" >&2; exit 1; }
cp tools/web/vercel.json build_web/vercel.json
cp tools/web/share.jpg build_web/share.jpg # the link preview picture (export_presets.cfg html/head_include names it)
if [ "${TF_GATE_L:-0}" = 1 ]; then
  cp tools/web/about.html build_web/about.html # the about page (feature front): who made the game and how; links the legal pages
  python3 tools/web/add_footer.py build_web # the footer: privacy, terms, contact, how to report; fails on a broken link
  for f in about.html legal/privacy.html legal/terms.html legal/contact.html legal/report.html; do # what the game links
    [ -s "build_web/$f" ] || { echo "web_build.sh: gate L: build_web/$f is missing" >&2; exit 1; }
  done
  ! grep -lE 'DRAFT|TODO|lawyer' build_web/about.html build_web/legal/*.html || { echo "web_build.sh: gate L: a draft mark is still on a page" >&2; exit 1; }
fi
# the link preview: the page carries its tags and the picture they name (a preset edited in the editor can drop them)
grep -q 'property="og:image" content="[^"]*share.jpg"' build_web/index.html && grep -q 'name="twitter:card"' build_web/index.html \
  || { echo "web_build.sh: index.html has no og:image / twitter:card tags (export_presets.cfg html/head_include)" >&2; exit 1; }
# Brotli 11 and gzip 9 twins of every file (index.wasm.br, index.wasm.gz, ...) for a host that serves precompressed
# files, then the first load as served with Accept-Encoding br: the build fails when it grows above the ratchet in
# tools/web/first_load.mjs. Vercel compresses on the fly and does not use the twins by itself: first_load.mjs says what
# it would need (UNVERIFIED until a deploy is checked with curl).
node tools/web/shareclip_inject.mjs build_web # the share clip recorder and the link page clip.html (lane shareclip)
node tools/web/first_load.mjs --dir build_web --compress
du -sh build_web

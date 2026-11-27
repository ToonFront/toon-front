#!/usr/bin/env bash
# Toon Front match server on Railway: one command from the committed tree to a running service.
#   tools/server/deploy.sh [--local]     --local: build and run the image here on 127.0.0.1:9191 instead
# Builds the context from `git archive HEAD` (never the working tree), without what a server never loads
# (builds, cinema, tests, docs), plus the Godot 4.3 binary from this machine (no download in the image).
# Railway: project "toon-front", service "server", EU region, Serverless on (it sleeps when nobody plays and
# wakes on the first connection). Players join with ?server=wss://<domain> (Railway's edge adds TLS).
# Needs RAILWAY_API_TOKEN in the environment; never `railway login`.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
GODOT_BIN="${GODOT_BIN:-$(readlink -f "$(command -v godot)")}"
"$GODOT_BIN" --version | grep -q '^4\.3\.stable' || { echo "deploy.sh: need Godot 4.3 stable, got $("$GODOT_BIN" --version)" >&2; exit 1; }
ctx="${TF_SERVER_CTX:-$HOME/toon-front-lanes/_deploy/server}"   # on disk, never /tmp (tmpfs)
rm -rf "$ctx" && mkdir -p "$ctx/game"
rev=$(git rev-parse --short HEAD)
# from the repo root: run in a subdirectory, git archive also filters by that directory and the subtree comes out empty
git -C "$(git rev-parse --show-toplevel)" archive "HEAD:$(git rev-parse --show-prefix)" | tar x -C "$ctx/game"
[ -f "$ctx/game/project.godot" ] || { echo "deploy.sh: the archive has no project.godot" >&2; exit 1; }
(cd "$ctx/game" && rm -rf build build_web assets/cinema data/cinema node_modules src tests ./*.md package*.json)
cp "$ctx/game/tools/server/Dockerfile" "$ctx/Dockerfile"   # the committed one
cp "$GODOT_BIN" "$ctx/godot"
echo "context: $(du -sh "$ctx" | cut -f1) at $rev"
if [ "${1:-}" = "--local" ]; then
  podman build -q -t toonfront-server "$ctx"
  exec podman run --rm --name toonfront-server -e PORT=8080 -p 127.0.0.1:9191:8080 toonfront-server
fi
: "${RAILWAY_API_TOKEN:?export RAILWAY_API_TOKEN from tools/knowledge_mcp/.env}"
railway up "$ctx" --project "${RAILWAY_PROJECT:?set RAILWAY_PROJECT to the toon-front project id}" \
  --service server --environment production --detach --path-as-root -m "toon-front $rev"

#!/usr/bin/env bash
# Puts the private asset files in place: the files listed in data/private_assets.txt (the Mixamo-derived characters and
# the acting clips). They live in a private repository; this public one holds only their list and their sha256.
#
#   tools/fetch_assets.sh                  fetch the pinned commit of the private asset repository, copy the files in
#   tools/fetch_assets.sh --from DIR       copy them from a folder that holds the same paths (a checkout or a backup)
#   tools/fetch_assets.sh --check          only say which files are installed (exit 1 when one is missing or differs)
#
# Access: ASSETS_TOKEN in the environment (a GitHub token with read access to the repository; the CI uses this), else
# your own git credentials for github.com (ssh or a credential helper). ASSETS_REPO overrides the repository URL.
#
# Why a pinned clone and not a git submodule: a submodule that points at a private repository makes every public
# `git clone --recursive` fail with an access error, and the CI's checkout would need the token in its own step. A
# pinned clone is opt-in, the pin (ASSETS_SHA below) and each file's sha256 (data/private_assets.txt) are public and
# reviewed like code, and a file that differs from its hash is refused.
#
# Without these files the game plays with the robot fallback skin, and the tests that need them print SKIP lines.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIST="$ROOT/data/private_assets.txt"
ASSETS_REPO="${ASSETS_REPO:-https://github.com/ToonFront/toon-front-assets.git}"
ASSETS_SHA="${ASSETS_SHA:-37a57a032876e721d1daa7dce3c60029619e85fa}"   # the pinned commit of the asset repository: set it when that repository has its first commit

entries() { grep -v '^#' "$LIST" | grep -v '^[[:space:]]*$'; }

check() {  # prints one line a file; returns 1 when any is missing or differs
  local bad=0 hash path
  while read -r hash path; do
    if [ ! -f "$ROOT/$path" ]; then echo "missing  $path"; bad=1
    elif [ "$(sha256sum "$ROOT/$path" | cut -d' ' -f1)" != "$hash" ]; then echo "differs  $path"; bad=1
    else echo "ok       $path"; fi
  done < <(entries)
  return $bad
}

install_from() {  # copy every listed file from $1, each checked against its sha256 before it is copied
  local src="$1" hash path n=0
  while read -r hash path; do
    [ -f "$src/$path" ] || { echo "fetch_assets: $path is not in $src" >&2; exit 1; }
    [ "$(sha256sum "$src/$path" | cut -d' ' -f1)" = "$hash" ] || {
      echo "fetch_assets: $path in $src does not match its sha256 in data/private_assets.txt (wrong commit?)" >&2; exit 1; }
    mkdir -p "$ROOT/$(dirname "$path")"
    cp "$src/$path" "$ROOT/$path"
    n=$((n + 1))
  done < <(entries)
  echo "fetch_assets: $n private asset files in place. A first run after this: godot --headless --import --path ."
}

case "${1:-}" in
  --check) check; exit $? ;;
  --from) [ -n "${2:-}" ] || { echo "usage: tools/fetch_assets.sh --from DIR" >&2; exit 2; }
          install_from "$(cd "$2" && pwd)"; exit 0 ;;
  "") ;;
  *) sed -n '2,9p' "$0"; exit 2 ;;
esac

[ -n "$ASSETS_SHA" ] || { echo "fetch_assets: the private asset repository is not pinned yet (ASSETS_SHA is empty in tools/fetch_assets.sh)." >&2
                          echo "Set ASSETS_SHA=<commit> in the environment, or use --from DIR." >&2; exit 2; }
command -v git >/dev/null || { echo "fetch_assets: git is not on the PATH" >&2; exit 2; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
git -C "$TMP" init -q
auth=()
if [ -n "${ASSETS_TOKEN:-}" ]; then  # the token goes in a header for this one command, never into a URL or a config file
  auth=(-c "http.extraHeader=Authorization: Basic $(printf 'x-access-token:%s' "$ASSETS_TOKEN" | base64 | tr -d '\n')")
fi
if ! git -C "$TMP" "${auth[@]}" fetch -q --depth 1 "$ASSETS_REPO" "$ASSETS_SHA" 2>"$TMP/err"; then
  echo "fetch_assets: could not fetch $ASSETS_SHA from $ASSETS_REPO." >&2
  echo "It is a private repository: set ASSETS_TOKEN, or use git credentials with read access. git said:" >&2
  sed 's/^/  /' "$TMP/err" >&2; exit 1
fi
git -C "$TMP" -c advice.detachedHead=false checkout -q FETCH_HEAD
install_from "$TMP"

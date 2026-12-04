#!/usr/bin/env bash
# gh_native.sh: build the Windows and Linux desktop exports of THIS tree on GitHub Actions (lane native, 2026-12-03).
# Same gates as the lane's gh_batch.sh (public export, public_check --final, gitleaks; on any FAIL nothing is
# pushed), then one commit on top of public main with tools/native/native_build.yml as tests.yml, pushed as
# ci/<lane>-native-<sha>-<stamp>, dispatched, watched, the artifacts pulled, the branch deleted.
#   cd <working tree>; tools/native/gh_native.sh [--dry] [--keep-branch] [--cpuref]
#   --cpuref: instead of the build, run tools/native/native_cpuref.yml (the frame-time tool headless on the runner: a free CPU
#   reference point, the runner CPU named from /proc/cpuinfo; artifacts in art/native-cpuref/).
# Output: <lane>/.runs/ghn/run-<stamp>/ (report.txt, art/native-builds/*.zip, art/native-logs/, jobs.txt).
# ARTIFACT ONLY: nothing is released or deployed. Exit: 0 = job green, 1 = gate or job red, 2 = usage or setup.
set -u
LANES="$(dirname "$(git rev-parse --show-toplevel)")" # the folder that holds the lane trees
REPO="${TF_GH_REPO:-ToonFront/toon-front}"
CALLER="$PWD"
case "$CALLER" in "$LANES"/*) ;; *) echo "gh_native.sh: run it from a working tree"; exit 2;; esac
case "$CALLER" in *" "*) echo "gh_native.sh: the path has a space"; exit 2;; esac
LANE=${CALLER#"$LANES/"}; LANE=${LANE%%/*}
LROOT="$LANES/$LANE"
DRY=0; KEEPBR=0; YML=native_build.yml
for a in "$@"; do case "$a" in --dry) DRY=1;; --keep-branch) KEEPBR=1;; --cpuref) YML=native_cpuref.yml;; *) sed -n 2,11p "$0"; exit 2;; esac; done
[ -f "$CALLER/tools/native/$YML" ] || { echo "gh_native.sh: no tools/native/$YML here"; exit 2; }
STAMP=$(date +%Y%m%d-%H%M%S); mkdir -p "$LROOT/.runs/ghn"
D="$LROOT/.runs/ghn/run-$STAMP"; n=1; until mkdir "$D" 2>/dev/null; do D="$LROOT/.runs/ghn/run-$STAMP-$n"; n=$((n+1)); done
export TMPDIR="$D/tmp"; mkdir -p "$TMPDIR"
TOP=$(git -C "$CALLER" rev-parse --show-toplevel) || exit 2
SHA=$(git -C "$TOP" rev-parse --short=7 HEAD)
[ -n "$(git -C "$TOP" status --porcelain --untracked-files=no)" ] && echo "== note: uncommitted changes in tracked files travel too"
echo "== gh_native.sh lane $LANE tree $SHA, logs $D"
BR=""; RID=""; PUB="$D/pub"
cleanup() {
  local rc=$?
  if [ -n "$RID" ] && [ "$(gh run view "$RID" -R "$REPO" --json status --jq .status 2>/dev/null)" != completed ]; then
    gh run cancel "$RID" -R "$REPO" >/dev/null 2>&1 && echo "gh_native.sh: cancelled run $RID"
  fi
  if [ -n "$BR" ] && [ "$KEEPBR" = 0 ]; then git -C "$PUB" push -q origin --delete "$BR" 2>/dev/null && echo "== branch $BR deleted"; fi
  rm -rf "$D/src" "$D/export" "$PUB" "$D/snap" "$TMPDIR"; exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

SNAP="$D/snap"; mkdir -p "$SNAP" "$D/src"
rsync -a --exclude .runs --exclude .git --exclude .godot --exclude '.env*' --exclude build_native --exclude build_web "$CALLER/" "$SNAP/"
git -C "$TOP" ls-files -z | rsync -a --from0 --ignore-missing-args --files-from=- "$SNAP/" "$D/src/"
git -C "$D/src" init -q && git -C "$D/src" add -A && \
  git -C "$D/src" -c user.name=gh-native -c user.email=gh-native@localhost commit -q -m "lane $LANE $SHA" || { echo "gh_native.sh: could not stage the tree"; exit 2; }
if ! "$D/src/tools/release/export_public.sh" "$D/export" > "$D/export.txt" 2>&1; then
  grep -E "^(export_public|public_check)" "$D/export.txt" | head -n 5
  [ -d "$D/export" ] && python3 -B "$D/src/tools/release/public_check.py" --root "$D/export" --max 0 2>&1 | grep -E "^FAIL " | head -n 30
  echo "gh_native.sh: the public export FAILED. Nothing was pushed. Log: $D/export.txt"; exit 1
fi
tail -n 1 "$D/export.txt"

git clone -q --reference-if-able "$LANES/_pub_w3" --dissociate --single-branch -b main "https://github.com/$REPO.git" "$PUB" || { echo "gh_native.sh: could not clone $REPO"; exit 2; }
PIN=$(grep -m1 '^ASSETS_SHA=' "$PUB/tools/fetch_assets.sh")
cp "$PUB/data/private_assets.txt" "$D/public_private_assets.txt"
rsync -a --delete --exclude .git "$D/export/" "$PUB/"
sed -i "s|^ASSETS_SHA=.*|$PIN|" "$PUB/tools/fetch_assets.sh"
if ! cmp -s "$PUB/data/private_assets.txt" "$D/public_private_assets.txt"; then
  echo "gh_native.sh: this tree changed data/private_assets.txt; the asset repo pin has the old files. Ask main. Nothing was pushed."; exit 1
fi
cp "$CALLER/tools/native/$YML" "$PUB/.github/workflows/tests.yml"
git -C "$PUB" add -A
python3 -B "$D/src/tools/release/public_check.py" --root "$PUB" --final --quiet > "$D/public_check.txt" 2>&1 || {
  python3 -B "$D/src/tools/release/public_check.py" --root "$PUB" --final 2>&1 | grep -E "^FAIL" | head -n 20
  echo "gh_native.sh: public_check --final FAILED on the commit. Nothing was pushed."; exit 1; }
tail -n 1 "$D/public_check.txt"
gitleaks dir "$D/export" --no-banner --redact > "$D/gitleaks.txt" 2>&1 || {
  grep -E "File:|RuleID:" "$D/gitleaks.txt" | head -n 20; echo "gh_native.sh: gitleaks found a leak. Nothing was pushed."; exit 1; }
git -C "$PUB" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" \
  commit -q --allow-empty -m "CI native build of a development tree ($LANE $SHA)" || { echo "gh_native.sh: commit failed"; exit 2; }
gitleaks git "$PUB" --log-opts=-1 --no-banner --redact >> "$D/gitleaks.txt" 2>&1 || { echo "gh_native.sh: gitleaks found a leak in the commit. Nothing was pushed."; exit 1; }
echo "== gates PASS: public_check --final, gitleaks (dir + commit): no leaks"
[ "$DRY" = 1 ] && { echo "== dry: nothing pushed"; exit 0; }

BR="ci/$LANE-native-$SHA-$STAMP-$$"
PUSHED=0
for w in 0 8 20; do
  sleep "$w"; git -C "$PUB" push -q origin "HEAD:refs/heads/$BR" > "$D/push.txt" 2>&1 && { PUSHED=1; break; }
  echo "gh_native.sh: push rejected, $(tail -n 3 "$D/push.txt" | tr '\n' ' ')"
done
[ "$PUSHED" = 1 ] || { BR=""; echo "gh_native.sh: push failed 3 times"; exit 2; }
gh workflow run tests.yml -R "$REPO" --ref "$BR" > /dev/null || { echo "gh_native.sh: dispatch failed"; exit 2; }
for _ in $(seq 60); do
  RID=$(gh run list -R "$REPO" --workflow tests.yml --branch "$BR" --event workflow_dispatch -L 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null)
  [ -n "$RID" ] && break; sleep 3
done
[ -n "$RID" ] || { echo "gh_native.sh: the dispatched run never showed up"; exit 2; }
echo "== pushed $BR, run https://github.com/$REPO/actions/runs/$RID"
gh run watch "$RID" -R "$REPO" -i 30 > "$D/watch.txt" 2>&1
gh run view "$RID" -R "$REPO" --json status,conclusion,createdAt,updatedAt,jobs > "$D/run.json"
python3 - "$D/run.json" > "$D/jobs.txt" <<'EOF'
import json, sys
from datetime import datetime as dt
r = json.load(open(sys.argv[1])); t = lambda s: dt.fromisoformat(s.replace("Z", "+00:00"))
for j in r["jobs"]:
    for s in j.get("steps", []):
        d = (t(s["completedAt"]) - t(s["startedAt"])).total_seconds() if s.get("completedAt") and s.get("startedAt") else 0
        print(f"{s['name'][:70]:70} {s['conclusion'] or s['status']:9} {d:5.0f} s")
print(f"RUN {r['status']} {r['conclusion']} wall {(t(r['updatedAt']) - t(r['createdAt'])).total_seconds():.0f} s")
EOF
cat "$D/jobs.txt"
mkdir -p "$D/art"; gh run download "$RID" -R "$REPO" -D "$D/art" > /dev/null 2>&1 || echo "gh_native.sh: some artifacts did not download"
gh run view "$RID" -R "$REPO" --log > "$D/job.log" 2>&1
grep -E "PASS |FAIL |INFO |RESULT |REPORT-ONLY|CPUREF|planted |smoke rc|Templates|^build.*(du|[0-9]+(M|K))" "$D/job.log" | sed 's/^[^\t]*\t[^\t]*\t//' | head -n 120 > "$D/report.txt"
cat "$D/report.txt"
CONC=$(python3 -c "import json; print(json.load(open('$D/run.json'))['conclusion'])")
echo "== conclusion $CONC; artifacts in $D/art"
[ "$CONC" = success ] || exit 1
# the artifacts outlive the cleanup: move them next to the logs
exit 0

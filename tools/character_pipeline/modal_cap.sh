#!/usr/bin/env bash
# Monthly stop for model builds on Modal (2026-12-02): Modal's 30 USD a month = fixed apps ~11 + cloud tests 4
# + models 15. Exit 0 when this month's spend of every toon-front-trellis* app plus the next mesh (EST, default 0.30
# USD) stays at or under TF_MODEL_CAP (default 15); exit 1 with the numbers otherwise. A failed billing read exits 2
# (no build on an unknown spend). usage: modal_cap.sh [est_usd]
set -uo pipefail
CAP=${TF_MODEL_CAP:-15}; EST=${1:-0.30}
B=$(timeout 90 modal billing report --start "$(date +%Y-%m-01)" --end "$(date -d tomorrow +%F)" -r d --json 2>/dev/null) \
  || { echo "modal_cap: billing report failed: no build" >&2; exit 2; }
python3 -I - "$CAP" "$EST" "$B" <<'PY'
import sys, json
cap, est, raw = float(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
spent = sum(float(r["cost"]) for r in json.loads(raw) if str(r.get("description", "")).startswith("toon-front-trellis"))
ok = spent + est <= cap
print(f"modal_cap: models this month {spent:.2f} + next {est:.2f} {'<=' if ok else '>'} cap {cap:.2f} USD")
sys.exit(0 if ok else 1)
PY

#!/usr/bin/env bash
# The browser side of online play, checked on this machine alone: the three ways to test before any hosting
# (NET.md), with headless Chrome pages in place of the people. Nothing leaves the machine.
#
#   tools/web_build.sh && tools/net_web_check.sh          (about 1.5 minutes)
#
# The pages draw on the machine's GPU (CHROME_GL, default "--use-angle=vulkan --ignore-gpu-blocklist --enable-gpu").
# Software drawing (CHROME_GL="--use-angle=swiftshader --enable-unsafe-swiftshader") works on a quiet machine only:
# measured here at load 40, a page then needs more than three minutes for its first frame and never says HELLO.
#
# It starts a native match server, serves build_web/ on 127.0.0.1, and opens:
#   TabOne       ?server=ws://127.0.0.1:PORT&lag=150&jitter=20&loss=2        step 1, on a simulated bad line
#   TabTwo       ?server=ws://127.0.0.1:PORT                                 step 1, clean line (offers WebRTC)
#   Desk         a native client with lag=150 jitter=20 loss=2 (its HUD line is read from its report)
#   TabLan       the page from a plain-http, non-localhost origin (as a phone on the Wi-Fi sees the laptop), with
#                Chrome's "treat this origin as secure" switch, ?server=ws://lanhost.test:PORT&transport=ws
#   TabPlain     the same origin without the switch: the engine must refuse it and say why (step 2's catch)
#   TabWss       ?server=wss://localhost:TLS&transport=ws through a local TLS front (step 3's tunnel address)
# "lanhost.test" exists only inside these Chrome processes (mapped to 127.0.0.1).
# Exit 0 when every seat was taken as expected, each client's commands reached the server, TabPlain was refused, and
# every seat went back to its bot when the pages closed.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.."
GODOT="${GODOT:-godot}"
CHROME="${CHROME:-google-chrome}"
CHROME_GL="${CHROME_GL:---use-angle=vulkan --ignore-gpu-blocklist --enable-gpu}"
# PLAY: seconds each group plays once it is seated. WAIT: the longest a group may take to load and be seated.
PORT=${PORT:-9090}; TLS=${TLS:-9091}; HTTP=${HTTP:-9092}; PLAY=${PLAY:-20}; WAIT=${WAIT:-90}
W="$PWD/build/net_web_check"
command -v "$CHROME" >/dev/null || { echo "net_web_check.sh: no $CHROME on the PATH"; exit 2; }
[ -s build_web/index.pck ] || { echo "net_web_check.sh: no web build (run tools/web_build.sh first)"; exit 2; }
for p in $PORT $TLS $HTTP; do ss -ltn | grep -q ":$p " && { echo "net_web_check.sh: port $p is busy"; exit 2; }; done
rm -rf "$W"; mkdir -p "$W"
PIDS=()
stop_all() { for p in "${PIDS[@]}"; do [ "$p" -gt 1 ] && kill "$p" 2>/dev/null; done; }
trap stop_all EXIT

"$GODOT" --headless --path . -- server port=$PORT map=cove report="$W/server.jsonl" quit_after=$((2 * (WAIT + PLAY) + 120)) > "$W/server.log" 2>&1 &
SERVER=$!; PIDS+=($SERVER)
(cd build_web && exec python3 -m http.server $HTTP --bind 127.0.0.1) > "$W/http.log" 2>&1 &
PIDS+=($!)
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$W/key.pem" -out "$W/cert.pem" -days 2 -subj /CN=localhost \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" > "$W/openssl.log" 2>&1
python3 tests/lib/net_tls_proxy.py $TLS $PORT "$W/cert.pem" "$W/key.pem" > "$W/tls.log" 2>&1 &
PIDS+=($!)
for i in $(seq 1 60); do grep -q '"listening"' "$W/server.jsonl" 2>/dev/null && break; sleep 0.5; done
grep -q '"listening"' "$W/server.jsonl" 2>/dev/null || { echo "net_web_check.sh: the server did not start"; tail -5 "$W/server.log"; exit 1; }

page() { # name, url, extra chrome switches...
  local name=$1 url=$2; shift 2
  mkdir -p "$W/profile_$name"
  "$CHROME" --headless=new $CHROME_GL --no-first-run --no-default-browser-check \
    --disable-background-networking --disable-component-update --disable-sync --disable-default-apps \
    --autoplay-policy=no-user-gesture-required --user-data-dir="$W/profile_$name" --window-size=960,540 \
    --enable-logging=stderr --v=0 --remote-debugging-port=0 --host-resolver-rules="MAP lanhost.test 127.0.0.1, MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost" "$@" "$url" > "$W/$name.log" 2>&1 &
  PIDS+=($!)
  PAGES+=($!)
}
PAGES=()
LOCAL="http://127.0.0.1:$HTTP/index.html"
LAN="http://lanhost.test:$HTTP/index.html"
# waits until the server has seated every name given (or WAIT seconds), then lets them play
play() {
  local deadline=$(( $(date +%s) + WAIT )) name all
  while [ "$(date +%s)" -lt "$deadline" ]; do
    all=1
    for name in "$@"; do grep -q "\"seated\".*\"name\":\"$name\"" "$W/server.jsonl" || all=0; done
    [ "$all" = 1 ] && break
    sleep 1
  done
  sleep "$PLAY"
}
# group 1: step 1 (solo): two pages and the desktop client
page TabOne "$LOCAL?server=ws://127.0.0.1:$PORT&name=TabOne&team=blue&lag=150&jitter=20&loss=2&rtc_debug=1"
page TabTwo "$LOCAL?server=ws://127.0.0.1:$PORT&name=TabTwo&team=red&rtc_debug=1"
"$GODOT" --headless --path . -- connect=ws://127.0.0.1:$PORT name=Desk team=blue lag=150 jitter=20 loss=2 pilot=walk report="$W/desk.jsonl" quit_after=$((WAIT + PLAY + 60)) > "$W/desk.log" 2>&1 &
DESK=$!; PIDS+=($DESK)
play TabOne TabTwo Desk
cp "$W/server.jsonl" "$W/server_group1.jsonl"
for p in "${PAGES[@]}" $DESK; do kill "$p" 2>/dev/null; done
PAGES=()
sleep 8 # a closed page's socket ends at once; a killed process is noticed after the server's 5 s of silence
# group 2: step 2 (a LAN-like origin, with and without Chrome's switch) and step 3 (wss://)
page TabLan "$LAN?server=ws://lanhost.test:$PORT&transport=ws&name=TabLan&team=blue" --unsafely-treat-insecure-origin-as-secure="http://lanhost.test:$HTTP"
page TabPlain "$LAN?server=ws://lanhost.test:$PORT&transport=ws&name=TabPlain&team=red"
page TabWss "$LOCAL?server=wss://localhost:$TLS&transport=ws&name=TabWss&team=red" --ignore-certificate-errors
play TabLan TabWss
cp "$W/server.jsonl" "$W/server_group2.jsonl"
for p in "${PAGES[@]}"; do kill "$p" 2>/dev/null; done
sleep 8
cp "$W/server.jsonl" "$W/server_after.jsonl"
stop_all
wait 2>/dev/null
trap - EXIT

python3 - "$W" <<'PY'
import json, re, sys, os
W = sys.argv[1]
def rows(name):
    out = []
    for line in open(os.path.join(W, name), errors="replace"):
        try: out.append(json.loads(line))
        except ValueError: pass
    return out
after = rows("server_after.jsonl")
seated = {r["name"]: r for r in after if r.get("event") == "seated"}
peers = {}
stats = []
for group in ("server_group1.jsonl", "server_group2.jsonl"): # each group's last report while its clients played
    group_stats = [r for r in rows(group) if r.get("event") == "stats"]
    if group == "server_group1.jsonl":
        stats = group_stats
    for p in (group_stats[-1]["peers"].values() if group_stats else []):
        peers[p["name"]] = p
left = {r["bot"] for r in after if r.get("event") == "left"}
desk = [r for r in rows("desk.jsonl") if r.get("event") == "stats"]
def console(name):
    text = open(os.path.join(W, name + ".log"), errors="replace").read()
    return [re.sub(r'^.*CONSOLE:\d+\] ', "", l)[:200] for l in text.splitlines() if "CONSOLE" in l]
ok = True
def check(label, good, detail=""):
    global ok
    ok = ok and bool(good)
    print("%s  %s%s" % ("PASS" if good else "FAIL", label, ("   [" + str(detail) + "]") if detail != "" else ""))
for name, what in [("TabOne", "step 1: a browser page on a simulated 150 ms line"), ("TabTwo", "step 1: a second page, clean line"),
                   ("Desk", "step 1: the desktop client"), ("TabLan", "step 2: a page from a plain-http LAN-like origin, switch on, transport=ws"),
                   ("TabWss", "step 3: a page joining through wss:// with transport=ws")]:
    p = peers.get(name, {})
    check("%s (%s) took a seat and its commands reach the server" % (name, what), name in seated and p.get("last_seq", 0) > 60,
          "seat %s, bot %s, %s commands, channel %s" % (seated.get(name, {}).get("seat"), seated.get(name, {}).get("bot"), p.get("last_seq"), p.get("channel")))
teams = {n: seated[n]["team"] for n in seated}
check("the sides asked for were given (blue: TabOne, TabLan, Desk; red: TabTwo, TabWss)",
      all(teams.get(n) == 0 for n in ("TabOne", "TabLan", "Desk")) and all(teams.get(n) == 1 for n in ("TabTwo", "TabWss")), teams)
check("TabLan and TabWss stay on the WebSocket (transport=ws)", peers.get("TabLan", {}).get("channel") == "websocket" and peers.get("TabWss", {}).get("channel") == "websocket")
plain = open(os.path.join(W, "TabPlain.log"), errors="replace").read()
refused = [l.strip()[:120] for l in plain.splitlines() if "Secure Context" in l]
check("step 2's catch: without the switch the engine refuses a plain-http LAN origin and says why", "TabPlain" not in seated and refused, (refused or ["no refusal in its console"])[0])
hud = desk[-1].get("hud_ping", "") if desk else ""
check("the desktop client's HUD shows the ping and the simulated line", "simulated: +150 ms, +/-20 ms, 2 % loss" in hud and hud.startswith("Ping "), hud)
if desk:
    d = desk[-1]
    # (not a gate: two software-drawn browser pages share the machine with it; tests/suites/net_lag.gd measures this)
    print("--- desktop client at 150 ms beside the pages: prediction p95 %.4f m, %.1f snapshots a second, frame stall up to %.0f ms" % (
        d.get("pred_err_p95", 9), d.get("snaps", 0) / max(1.0, d.get("since_join_s", 1)), d.get("frame_gap_max_ms", -1)))
bots = {seated[n]["bot"] for n in seated}
check("when the pages close every seat goes back to its bot (%d seats)" % len(bots), bots and bots <= left, sorted(bots - left))
errors = [l for l in open(os.path.join(W, "server.log"), errors="replace").read().splitlines()
          if l.startswith(("ERROR", "SCRIPT ERROR", "USER ERROR")) and 'Parameter "m" is null' not in l]
check("the server's console has no engine or script error", not errors, errors[:2])
print("--- channels: " + ", ".join("%s %s" % (n, p.get("channel")) for n, p in sorted(peers.items())))
busy = [r["vcpu"] for r in stats if r.get("humans", 0) >= 3 and r.get("vcpu", -1) >= 0]
if busy:
    print("--- server with 3 humans (2 pages, 1 desktop): %.3f vCPU mean over %d s" % (sum(busy) / len(busy), len(busy)))
for name in ("TabOne", "TabTwo", "TabLan", "TabWss"):
    bad = [l for l in console(name) if ("ERROR" in l or "Uncaught" in l) and "Pointer Lock" not in l and "AudioContext" not in l]
    print("--- %s console errors: %s" % (name, bad[:3] if bad else "none (beside the pointer-lock and audio notes a page without a click prints)"))
    rtc = [l for l in console(name) if "[webrtc]" in l]
    if rtc:
        print("    webrtc: " + rtc[-1])
print("NET WEB CHECK: %s   (logs: %s)" % ("GREEN" if ok else "RED", W))
sys.exit(0 if ok else 1)
PY

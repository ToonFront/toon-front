---
id: 202611-toon-front-net
title: "Toon Front online: the netcode proof"
type: note
domain: personal
tags: [godot, game, fun-project, netcode]
status: active
created: '2026-11-16'
updated: '2026-11-21'
source: ''
related: [202610-toon-front-play, 202611-toon-front-prd-end-state]
parent: ''
---

# Toon Front online: the netcode proof

The same project runs as a headless match server that decides everything. Desktop and web clients join it, bots
fill the empty seats, and a joiner takes over a bot's body mid-match. This is PRD phase 2 (sections 6 and 8).
Two wires behind one seam: WebSocket (always there; also the signalling channel and the fallback) and a WebRTC
data channel (unreliable, unordered) where the build has WebRTC. Networking is a mode: with no net argument the
game is the offline game it always was (every seeded match plays identically to the base, see "Offline").

## Hosted (since 2026-11-20)

- **Play:** `https://toonfront.ai-ag.dk/`: the public page plays online by default since gate L (2026-11-25). The
  project setting `toon_front/front/server_url` is `wss://server-production-ec17977e.up.railway.app` (wss: the page
  is https; the server runs WebSocket and declines a WebRTC offer, so the door needs no transport option). The
  installed app opens `./index.html` with no query and reads the same setting. A test never reads it: tests/run_all.sh
  and tests/lib/test_case.gd set `TF_NO_PUBLIC_SERVER`, and every headless Chrome resolves no host but 127.0.0.1.
  The direct link `?server=wss://server-production-ec17977e.up.railway.app&transport=ws` still skips the door.
  A phone (DeviceClass android or ios) skips the local beginner room: its first PLAY goes online (at the bottom tier),
  and the beginner room is its fallback; offline the phone runs every bot itself (feature mobile: 217 ms p95 / 6.6 fps
  offline, 127 ms / 10 fps online). A desktop keeps the beginner room first. `?offline=1` plays offline anywhere
  (lane phonenet, 2026-11-26; `tests/suites/phone_online.gd`).
  The server gives every player a generated name (`SAFETY.md`); a `name=` in the link is ignored.
- **Cold start:** the door's wake ping is the first connection, so the server wakes while the player reads. If PLAY
  comes while that ping is still unanswered, the door says "Waking the server..." and waits up to 20 s from the ping
  (`FrontConfig.WAKE_SECONDS`) instead of 5 s from the tap; a refused connection still plays offline at once.
  `tests/suites/front_wake.gd` checks it with a proxy that holds connections for 8, 15 and 30 s.
- **Server:** Railway project `toon-front`, service `server`, EU (europe-west4). Headless Godot 4.3 in a container
  (`tools/server/Dockerfile`), WebSocket on `$PORT`; Railway's edge adds TLS. WebSocket only: Railway has no public UDP,
  and the measured hit rate on WebSocket (99.4 %) is as good as WebRTC's.
- **Serverless:** the server sleeps after about 10 minutes with nobody connected and wakes on the first connection,
  so it costs only while people play (measured 465-565 MB and 0.2 vCPU while running). A join on a sleeping
  server took about 3 s from connect to WELCOME (measured 2026-11-20); the lost clock starts at WELCOME, so the
  wait shows no "Connection lost" (net_unit checks it).
- **Deploy:** `tools/server/deploy.sh` (needs `RAILWAY_API_TOKEN` and `RAILWAY_PROJECT=9b963487-d27a-4913-93b4-2a12c8899acb`);
  `--local` runs the same image on 127.0.0.1:9191. The web page: `TF_GATE_L=1 tools/web_build.sh` (gate L), then `vercel deploy --prod`
  from `build_web/` (it is linked to the Vercel project `toonfront`).
- **Logs:** `railway logs --json --project <id> --service server --environment production` (joins, leaves,
  timeouts, and every 10 s while someone is connected one stats line); `railway metrics --raw --since <ISO>` (CPU,
  memory, network every 30 s). Both need `RAILWAY_API_TOKEN` only. See "Where lag comes from".
- **Checked 2026-11-20:** a native client over `wss://` (58 ms round trip, prediction p95 4 mm) and the live page in
  headless Chrome on the GPU (it took a seat, ping 101 ms). A headless page drawing in software never sends HELLO
  and the server drops it after 5 s: test pages on the GPU.

## Rooms: many matches behind one port (M7 step 2, feature rooms, 2026-11-23)

- **What runs:** a room host holds the public port (`scripts/rooms/room_host.gd`, entry `scripts/rooms/room_host_main.gd`;
  no match scene). Each room is a child process: today's match server, unchanged, on a local port
  (`server port=<local> bind=127.0.0.1 transport=ws connect_limit=0` plus every option the host does not keep).
  The host reads a joiner's first packets (GUEST_TAG, QUEUE 132, PARTY_JOIN, POOL 131, HELLO), picks the room, opens
  one local WebSocket to it, replays the packets (QUEUE stays in the host) and relays the frames both ways. A crash
  ends one room, not the others.
- **Route on HELLO (M7 step 3, feature rooms3):** the room that holds the party code (an invite plays whatever its pool,
  D21) > else the one public queue, `RoomQueue.place` (`scripts/rooms/room_queue.gd`, GAME_DESIGN 12): pools first (a
  room of the joiner's pool, or an empty room, which takes it); keep ping under 120 ms, seats for the whole party on
  one side, 2 min or more left, not a blowout (a ticket gap of 30 % of the start); rank most humans (B14), then tier
  fit, then ping; no fit and under the cap: a new room on the next map at the party's tier (`map=`/`difficulty=`
  replace the host's own; a touch room's tier stays RoomPool's); at the cap: a room past the time/blowout rules, then
  one where the party splits, else REFUSED 130 naming the other pool (the door's offline fallback), or REFUSED_FULL.
- **The queue's packets (ids 132-134):** `QUEUE [132][party size 1-4][tier index, 255 = none]` client -> host just
  before HELLO (a client that sends none is a party of 1 at the host's tier); `ASK [133]` host -> room and
  `INFO [134][map][mode][tier][humans blue, red][bots blue, red][left_s u16][flags: blowout 1, one side 2, over 4]`
  room -> host. The host keeps one status socket a room (a connection with no HELLO; the room reports it once as
  `status_peer`) and asks once a second, and at once after a joiner it routed there is seated. Its view of a room:
  the last INFO aged by the time since, plus the humans routed in that INFO does not count yet, plus the seats a
  queued party of N holds on its side for 30 s (N-1, taken by the friends who follow its code). Ping 0 for every
  room: all of them run on one machine. Left: the tickets' bleed projection after 30 s of match, else 480 s minus the
  match time.
  A DOOR_PING goes to the party's room, else the busiest, else it opens one: the room is warm when PLAY is pressed.
- **Room codes, private rooms and the Rooms list (M7 step 4, feature rooms3, ids 135-139, `scripts/rooms/room_list.gd`):**
  every room has a 4-letter code from `FrontNet.CODE_LETTERS` (no vowels, no 0/O/1/I/L), unique among the live rooms;
  `ROOM_CODE [138][code]` goes to every human the host routes, before its WELCOME (the room's link).
  `MAKE [137][map][mode][tier][flags: one side 1]` just before HELLO opens a private room (child options `private=1`,
  `map=`, `mode=`, `difficulty=`, `one_side=1`, and `rotate=0` when a map was chosen): the queue and the list never
  show it, every pool may join it by code, its bots keep the tier its host set. No size and no rules yet (the match
  server has neither). `ROOM_JOIN [139][code]` before HELLO joins the room of that code (a public room keeps its pool
  rule); no live room has it: `REFUSED [3][139]`. `LIST_ASK [135][pool][party code]` (no HELLO) is answered at once
  with `LIST [136][n] n x [code][map][mode][tier][humans b, r][bots b, r][ping u16][flags: friend here 1, XP 2]`:
  the public rooms of the asker's pool (an empty room too), most humans first. XP: a public room, or a private room
  with 4 or more humans. Rooms stay together after a match: the child plays the next one with the same connections.
- **Rejoin (M7, feature rooms5, `scripts/rooms/room_rejoin.gd`, no new id):** a player who drops (no BYE, the room did not
  end it) keeps one seat on the same side of the same room for 120 s, keyed on the session tag (`GUEST_TAG`); the
  return within 120 s gets that room and side back, a later one goes to the queue. A page reload is a new session
  (the guest tag lives in memory only), so it goes to the queue.
- **New players and veteran rooms (M7, feature rooms5, `RoomQueue.veteran_gap`, no new id):** a new player is a profile
  with fewer than `RoomQueue.NEW_MATCHES` (5, ESTIMATE) finished matches; its door sends `QUEUE [132][1][easy]`, the
  bottom rung. A veteran room plays the top rung (hard). The queue never puts the two ends of the ladder in one room,
  at the cap too (it refuses instead: `REFUSED_FULL`; the door keeps "The server is full" up like a refusal by pool,
  then starts the offline bot match). A friend's link and a room code still win (section 11).
- **The cap:** env `TF_MAX_ROOMS` (or `max_rooms=`), default 2. Railway bills memory. At the cap, a joiner who fits
  no open room gets the refusal above, and no further child starts.
- **Memory a room (measured 2026-11-23, the Cove, 10 units):** the child 525 MB resident; the host 180 MB once.
  One room: about 0.7 GB; two rooms: about 1.2 GB (the single server before: 465-565 MB).
- **Close:** an empty room closes after `room_idle_s=` (default 60 s) and its child ends. With nobody connected no
  child runs and the host sends nothing, so the service still sleeps. A room that takes no connection within
  `room_boot_s=` (default 30 s) while someone waits is closed too.
- **Join time (4 runs):** a cold room 3.0-3.4 s from HELLO to WELCOME (the child's boot); a warm room (opened by the
  door's ping) 42-46 ms. A ping through the relay on localhost: median 10-13 ms (the test's frame and the server's
  tick included).
- **CPU (the relay's share, 4 runs):** the host 0.039-0.049 vCPU for one room of two humans firing; the child (10 units,
  bots playing) 0.27-0.30 vCPU; all on a crowded machine (load 0.52-0.64 a core, where CPU seconds run up to 1.8 times
  a quiet machine's). Budgets, checked only on a quiet machine: the relay 0.03 a room, a room in all 0.25. The host's
  loop sleeps 2 ms a frame while anyone is connected (a relayed packet waits at most that) and 20 ms while nobody is;
  it runs no Telemetry.
- **Safety:** every child sees its joiners from 127.0.0.1, so children run with `connect_limit=0` and the host runs
  NetGuard's rule 8 on the real address. WebSocket only: the host declines a WebRTC offer.
- **Deploy:** the image's CMD starts the host instead of the server (main applies it; `tools/server/Dockerfile`):
  `exec godot --headless --path /game --script res://scripts/rooms/room_host_main.gd -- port=${PORT:-8080} bind=0.0.0.0 transport=ws`.
  The children's console goes to the host's, so Railway's log shows both.
- **Test:** `rooms_host` (20 checks: two rooms side by side with no cross talk, the invite, the door ping, the idle close, the
  cap, NetGuard in the host, the cost). It runs 3 Godot processes in one slot, at `-j 1`. `rooms_queue` (the pure rule:
  tables and 5 seeds x 100 arrivals for B13 and B14) and `rooms_party` (a party of 2 through the host lands on one side
  of one new room; 3 Godot processes, `-j 1`).

## Where lag comes from: the stats line

Every 10 s (`stats_log=`), while anyone is connected, the server writes one line to its console (Railway keeps it):

```
[net server] stats 10 s: tick p95 2.3 ms, longest gap 17 ms, 0.12 vCPU, 481 MB | Ann: ping 48 ms, 60 fps (low 41), silent 120 ms, lost 0 | Bob: ...
```

| Field | What it is | Points at |
|---|---|---|
| tick p95, longest gap | the server's physics frame (wall ms), the longest wait between two ticks | the server, when over 16.7 ms |
| vCPU, MB | the server's CPU and resident memory | the host |
| ping | the client's own round trip (it sends it in each ping; the server only answers) | the line, read with fps |
| fps (low) | the client's frame rate now, and its lowest in the window | the laptop or browser |
| silent | the longest wait for that client's next packet | a frozen tab, a stall, a Wi-Fi gap |
| lost | commands that never arrived | packet loss |

The client reads the server's answers once a frame, so a low frame rate shows as ping too (10 fps adds up to
200 ms). A high ping with a good fps is the line; a high ping with a low fps is the machine. The HUD shows the
same two numbers: `Ping 48 ms   60 fps`. A client 5 s silent is dropped (the console says "peer N timed out").

First real use, 20 Nov (before the line existed): two laptops on one Wi-Fi saw 200-500 ms while the server used
0.3-0.43 of 8 vCPU; three seated drops in 10 minutes. The line was added to tell the Wi-Fi from the laptops next
time.

## Test it before any hosting: three steps

`tools/net_web_check.sh` runs all three on this machine with headless Chrome pages in place of people (about
1.5 minutes after `tools/web_build.sh`; nothing leaves the machine). Last run: GREEN, see "Measured".

### 1. Solo on this laptop

```bash
TF_GATE_L=1 tools/web_build.sh                            # the web build in build_web/ (about 1 minute)
godot --headless --path . -- server port=9080 &           # the server; note its PID ($!)
(cd build_web && python3 -m http.server 8060 --bind 127.0.0.1) &
godot --path . -- connect=ws://127.0.0.1:9080 name=Me lag=150 jitter=20 loss=2     # the desktop client
# and two browser WINDOWS side by side (a hidden tab is slowed down by the browser and stops sending):
#   http://127.0.0.1:8060/index.html?server=ws://127.0.0.1:9080&name=Ann&lag=150&jitter=20&loss=2
#   http://127.0.0.1:8060/index.html?server=ws://127.0.0.1:9080&name=Bob
# when done: kill %1 %2 (the server and the page server, in the same shell)
```

- `lag=150 jitter=20 loss=2` (command line or page address) puts a bad line under that client only: 150 ms round
  trip (75 ms each way), +/- 20 ms uniform jitter each way, 2 % of packets lost each way. Leave them out for a
  clean line. The HUD shows it: `Ping 171 ms  (simulated: +150 ms, +/-20 ms, 2 % loss)`.
- The map is the server's: `-- server port=9080 map=lighthouse` plays Lighthouse Point, and every client loads
  that map whatever its own setting says. After a match the server waits 10 s and starts the next one on the next
  map of the rotation (`rotate=0` keeps the map); clients follow without reconnecting. Play Again is greyed out
  online ("The next match starts in a moment").
- The killcam works online: after a death the last seconds replay from the killer's shoulder while the live match
  stays hidden behind it, and it ends before the respawn.

### 2. On the local network (a phone on the same Wi-Fi)

```bash
hostname -I                                               # the laptop's LAN address, e.g. 192.168.111.13
godot --headless --path . -- server port=9080 bind=0.0.0.0 &
(cd build_web && python3 -m http.server 8060 --bind 0.0.0.0) &
```

- The server listens on 127.0.0.1 unless `bind=` says otherwise (checked: without it another address of the
  machine is refused; with `bind=127.0.0.2` only that address answers).
- **Firewall (the design owner's step, not run by me):** `sudo firewall-cmd --add-port=9080/tcp --add-port=8060/tcp`
  opens both ports until the next reboot or `firewall-cmd --reload` (no `--permanent`). That covers the WebSocket.
  WebRTC uses random UDP ports (webrtc-native 1.2.2 has no setting for them), so on the LAN add `&transport=ws`
  to the address, or let the client fall back by itself after 10 s.
- **The secure-context catch, measured:** a page served over plain http from a LAN address is not a "secure
  context", and Godot 4.3's web page refuses to start there ("Secure Context - Check web server configuration
  (use HTTPS)"; net_web_check's TabPlain shows it). What works:
  - **Android Chrome:** open `chrome://flags/#unsafely-treat-insecure-origin-as-secure`, enter
    `http://192.168.111.13:8060`, relaunch. Then open
    `http://192.168.111.13:8060/index.html?server=ws://192.168.111.13:9080&transport=ws&name=Phone`.
    (Checked with the same Chrome switch here: net_web_check's TabLan runs from a plain-http non-localhost origin,
    takes a seat and plays.)
  - **iPhone:** Safari has no such switch: use step 3's tunnel for the page too (an https address is a secure
    context), even at home.

### 3. Friends over the internet, no host

The laptop runs the server; a temporary tunnel gives it a public `wss://` address. With a Cloudflare quick tunnel
(free, no account; installing `cloudflared` is the design owner's step, nothing was installed or run here):

```bash
godot --headless --path . -- server port=9080 &
cloudflared tunnel --url http://127.0.0.1:9080            # prints https://<random-words>.trycloudflare.com
```

Friends open `https://toonfront.ai-ag.dk/?server=wss://<random-words>.trycloudflare.com&transport=ws&name=Kim`.

- `wss://` is checked without a tunnel: `tests/lib/net_tls_proxy.py` ends TLS on localhost the way a tunnel does.
  A native client (`net_tls`, with `tls_ca=<cert>` to trust the test certificate) and a browser page
  (net_web_check's TabWss) join through it and play. A native client that was not told to trust the certificate
  is refused, and its HUD says the connection is lost. A real tunnel has a public certificate: no `tls_ca` needed.
- `transport=ws`: the tunnel carries the WebSocket only. WebRTC to a laptop behind a home router needs at least a
  STUN server and often a TURN relay; without them the client waits 10 s and falls back to the WebSocket anyway.
  To try WebRTC: `&ice=stun:stun.l.google.com:19302` (a public third-party STUN server; a TURN server adds
  `&ice=turn:host:3478&ice_user=...&ice_pass=...`). ICE servers are empty by default.
- The published site must carry this build first (a deploy: the design owner's call). Without it, a second tunnel serves the
  page from the laptop: `cloudflared tunnel --url http://127.0.0.1:8060`, then
  `https://<other-words>.trycloudflare.com/index.html?server=wss://<random-words>.trycloudflare.com&transport=ws`.
- Expect the tunnel's own delay on top (Cloudflare's nearest edge and back to the laptop).

## WebRTC

- **Install** (native builds only; the browser has WebRTC): `tools/fetch_webrtc.sh` downloads webrtc-native
  1.2.2-stable, checks its sha256 (`98e94469...f56e5`) and unpacks the `.gdextension`, the licences and the two
  Linux x86_64 libraries into `addons/webrtc_native/`. All of it is untracked: a `.gdextension` without its
  library makes Godot print an error at every start, which would fail the suite where the library is absent. The
  web export leaves the folder out (`export_presets.cfg` filter, and `tools/web_build.sh` moves it aside while it
  exports: Godot 4.3 copies `.godot/extension_list.cfg` into the web pack as it is). In this lane the files were
  copied from the lead's checksum-checked download; the script was not run.
- **How:** after the WebSocket connects, the client offers a data channel (negotiated id 1, unordered, never
  resent) over the WebSocket; the server answers; ICE candidates go the same way. Once the channel is open,
  commands, snapshots and pings take it; HELLO, WELCOME, ROSTER and BYE stay on the WebSocket. No channel within
  10 s (`rtc_timeout_ms=`), a server started with `transport=ws` (it declines), or a client with `transport=ws`:
  everything stays on the WebSocket. The protocol never notices.
- **Without the addon** (what the private repo's test runner sees, it copies tracked files only): checked from a
  `git archive` of the branch head. `tools/check.sh` exit 0, every net suite green on the WebSocket, net_rtc and
  the in-process channel check skipped with the reason.
- **Checked:** native to native (net_rtc, net_lag, net_session, net_cost), browser to native server
  (net_web_check: two pages opened their channel in 184 and 928 ms).

## Options (after `--`, or in the page address)

| Option | Where | What |
|---|---|---|
| `server` `port=N` | server | be the match server on port N |
| `map=<id>` | server | the map of the first match (`cove`, `lighthouse`); clients load the server's map |
| `rotate=0` | server | stay on the map after a match (default: the next map of the rotation) |
| `difficulty=normal` | server | the enemy bots' sheet (default normal, not the settings file of whoever runs it) |
| `commander=both\|blue\|red\|off` | server, offline | which teams the scripted commander leads (default both; PLAY.md "Squad orders"). Clients take no orders and have no order wheel |
| `bind=0.0.0.0` | server | listen on every interface (default 127.0.0.1) |
| `connect_limit=30` | server | new connections a minute from one address before REFUSED (busy); 0 = no limit. Behind Railway's edge every player has the proxy's address, so there it is a limit for the whole server |
| `lag_ms=200` | server | the most network lag a shot is compensated for (the shooter's interpolation delay is added on top) |
| `lagcomp=0` | server | no lag compensation (for the measurement) |
| `stats_log=10` | server | seconds between the console's stats lines while anyone is connected; 0 for none |
| `lean=0` | server | keep models, clips, effects, birds, the killcam and the replay ring (off by default: nobody watches a server) |
| `connect=ws://host:port` / `wss://` | client | join that server; `?server=` in the page address does the same |
| `tls_ca=<cert.pem>` | client | a certificate to trust for `wss://` besides the system's (native only; for tests) |
| `name=` `team=blue\|red` | client | a label only a test server's report file keeps (the server names every player: `SAFETY.md`); a side to ask for |
| `admin=<file>` | server | operator orders, a line each: `kick <seat> <cheating\|griefing\|other> [now\|match\|room]` (`SAFETY.md`) |
| `lag=150 jitter=20 loss=2 dup=0` | client | play on a simulated line (round trip ms, +/- ms each way, percent each way) |
| `transport=ws` | both | never WebRTC (client: no offer; server: decline offers) |
| `ice=stun:...,turn:...` `ice_user=` `ice_pass=` | both | ICE servers for WebRTC (none by default) |
| `rtc_timeout_ms=10000` `rtc_debug=1` | client | how long to wait for the channel; WebRTC signalling to the console |
| `interp_ms=100` | client | how far in the past the other units are drawn (the server believes at most 125) |
| `server_url=ws://...` | offline | offer "Play online" in the pause menu |
| `offline=1` | page, client | offline on any device: no server for the door (not even the project setting), no wake ping, no "Play online"; beats `?server=` (lane phonenet) |
| `netsim=lat=75,jit=20,loss=0.02,dup=0,ordered=0` | both | the simulator in its raw form; `netsim_up=` / `netsim_down=` for one direction |
| `report=/path.jsonl` `quit_after=S` | both | JSON lines a second for the tests; end after S seconds |
| `bots=idle` `immortal=1` `place_blue=x,z,yaw` `place_red=...` `pilot=...` `match_seconds=S` `test_kill=S` `max_fps=0` | tests | test switches |

In the game: the ping and the frame rate are in the top-left corner; a lost connection shows "Connection lost" (or "The server is
full", or a version or map mismatch) with "Try again" and "Play offline"; the pause menu has "Play offline" while
online and "Play online" when an address is configured.

## How it works

```
 client (60 Hz)                                   server (60 Hz, headless)
 ---------------------------------------------    -----------------------------------------------------------
 WELCOME names seat, match and map: the scene     [-1000] receive; run each NEW command at once with
   reloads on the server's map if it differs              NetSim.step (the code the client predicted with), a
 input -> NetCmd (move, yaw, pitch, buttons,              tick's credit each; repeats are stepped over unread
          aim ray, the view it saw)               ...the bots, the flags, the tickets (the offline game)...
 NetSim.step on the own unit  (prediction)        [+1000] close the tick: history for lag compensation,
 one packet a frame: the new command(s) and   -->         every 3rd tick a snapshot to each client (20 a
   the two before (WebRTC channel or WebSocket)           second), then one write to the sockets
 snapshot: the server's answer for command N  <--
   differs? put the unit there, run N+1.. again
   (reconcile, in a physics frame); model and
   camera glide over it
 others: drawn 100 ms in the past, between two
   snapshots, as puppets (UnitState.apply)
 a shot: flash, tracer, recoil at once; hit
   marker and damage only on the server's EV_HIT
```

- **Transport seam:** `scripts/net/net_transport.gd` is the only file that knows a socket. `NetConditions` (in the
  seam) adds latency, jitter, loss and duplication per direction, whichever wire a packet takes.
- **Lean, and silent:** a server match stops the models, effects, HUD and birds from processing (`NetServer._lean`)
  and plays no sound: every unit's voice is `silent` and every `WeaponFX` is off. A sound played under a node that
  does not process is never cleaned up in Godot 4.3: until 21 Nov the host grew 75 MB a minute in combat
  (0.48 to 1.2 GB in a 10-minute match). net_unit checks the silence, net_cost that memory stays flat over a match.
- **Packets** (`net_protocol.gd` version 2, `net_cmd.gd`): small binary records. A command is 7 bytes (+1 for rare
  buttons, +9 while firing). A snapshot is complete, not a delta: ten units at 13 bytes, about 220 bytes, 20 a
  second. WELCOME carries the map's id; a client that does not have that map says so and stays out.
- **Prediction is exact:** both ends run the same quantised commands through `NetSim.step`, and units do not
  collide with each other, so a correction is rare (a lost command, a respawn). A body placed from a snapshot gets
  the server's floor contact at once (`apply_floor_snap`); without it the first steps ran as a fall and a joiner
  started 3-4 cm off on Lighthouse Point's slopes. A shot's spread is seeded from the command's number on both
  ends: the client's tracer goes where the server's round went.
- **The round leaves the gun** (R1, `scripts/shot_line.gd`): the command's crosshair ray only finds the aim point (rewound
  bodies, live walls); the round then runs from the unit's gun point (the mount's weapon line, inside the body, yaw only:
  the same on both ends) to that point, and a wall on the way takes it. The server holds the crosshair ray's start to
  1.2 m from the chest (R2; honest starts measure 0.42-0.93 m, so none is moved; the 3.0 m "from the feet" check is gone).
- **The server's checks** (`scripts/net/net_guard.gd`, GAME_DESIGN 13.2 rules 1-4, 8, 9): a command with a NaN is
  dropped, its move and pitch held in range; a view naming a snapshot not yet sent is moved to the newest one sent; 60 s
  without input marks a seat idle and it earns no flag credit; `connect_limit` connections a minute per address. The
  report's `peers.<id>.guard` row and `refused_connects` count each.
- **Lag compensation** (`net_lag_comp.gd`): a firing command names the two snapshots its screen was drawing between
  and how far between; the server tests the shot against exactly that picture, with the hit boxes in maths
  (sphere and box, checked against the physics engine on 2000 rays) and the walls live.
- **Seats:** the server seats a bot where the offline player would stand. A joiner takes a bot's body on the side
  with fewer humans; its BotBrain stops; when the client leaves (goodbye, dropped socket, 5 s of silence) the brain
  starts again.
- **Replays on both ends:** a client runs the match clock itself between snapshots (kept within 0.25 s of the
  server's), knows a unit's respawn time at the kill, and announces respawns, so the replay ring, the killcam and
  the respawn countdown work as offline. "Placed" is tracked apart from `visible`, because the killcam and the
  finish replay hide the live units. A server match frees the killcam, the finish replay and the 10 s ring (a
  `record=<path>` recording of the whole match stays), posts no play statistics (the Telemetry autoload's sender
  is a no-op there), and sets its own bot difficulty.

### The 200 ms lag-compensation cap

PRD 6 said "lag compensation of at most 200 ms". At 150 ms round trip a shot's view is about 250 ms old when the
server runs it: 150 ms of network, about 15 ms of game loops, and the 100 ms the client draws the others in the
past on purpose (20 snapshots a second make that buffer at least 50 ms; 100 ms rides out one lost snapshot and the
jitter). A cap on the whole rewind clamps every such shot: measured on 15 Nov, the server then confirmed 11 % of
in-crosshair shots. So the 200 ms caps the shooter's network lag, and its interpolation buffer is added on top, the
way Source counts latency + lerp. The client declares its buffer in HELLO; the server believes at most 125 ms (2.5
snapshot intervals). The clients declare 100 ms, so the 125 ms clamp never cost a hit here (stall-free hit rate
98-99 % at 20 ms jitter); it is kept. `lag_ms=100` on the server gives the strict 200 ms total. PRD 6's rates line
says so now.

## Tests

```bash
GODOT=godot tests/run_all.sh --only net_unit,net_session,net_lag,net_rtc,net_tls,net_cost -j 4
TF_GATE_L=1 tools/web_build.sh && tools/net_web_check.sh  # the browser side, not part of run_all
```

- `net_unit` (20-40 s, in process): the simulator's statistics, packet round trips (commands, snapshots,
  WELCOME, repeats stepped over), the analytic hit boxes against the engine, the rewind and both caps, 240
  commands giving the same path twice, the puppet contract, the match roles, a server bound in process (viewer
  nodes gone, bot difficulty, no statistics posted), the touch aim assist on the online input path, the menu entry,
  the offline first minutes against `tests/net_offline_baseline.json`, and (with the extension) a WebRTC channel
  opening beside a WebSocket.
- `net_cheat` (15 s, in process): the server's checks against a hostile client: 10,000 hostile commands (speed, pitch,
  NaN, still running after), fire twice a tick for 50 s (rounds at most rate x time + 1), a forged ray start beyond a wall
  and round its edge (no `EV_HIT`), a view naming an unsent snapshot, 50 real connects in a minute (30 in, 20 refused
  "busy"), an idle seat on a flag (no credit). `net_unit` measures the honest crosshair ray starts from the real camera
  rig (hip, aimed, both shoulders, a wall hug, a folded arm, full shake) and checks the server moves none of them.
- `net_session` (50 s, real processes, 0 ms): join, play, drop, rejoin, goodbye; the bot swap both ways; a server
  on Lighthouse Point bound to another address, its client loading that map, killed once by the server (death,
  killcam over the hidden match, respawn), then the next match on the next map of the rotation; prediction against
  the server on both maps; the HUD's ping and "Connection lost"; server CPU; a client's bytes.
- `net_lag` (50 s): 75 ms each way, +/- 20 ms, 2 % loss; servers with and without lag compensation, a gunner and a
  strafer on each. Over WebRTC where it is installed (run_all adds `net_lag_ws` on the WebSocket then). The
  hit-rate gate is >= 95 % of the in-crosshair shots fired with no client frame over 100 ms; the rate over all
  shots and the number left out are reported beside it. Also the delay from a shot to its hit marker.
- `net_rtc` (20 s, skipped without the extension): a WebRTC client and a `transport=ws` client side by side, a
  server that declines.
- `net_tls` (20 s, needs openssl and python3): a client through `wss://`, and one that does not trust the
  certificate.
- `net_cost` (80 s, full runs or by name): a whole bots match at full speed (CPU seconds over match seconds, and
  memory flat within 40 MB from 30 s on), then eight humans and two bots in real time.
- CPU budgets (0.25 vCPU) fail a run only on a quiet machine (one-minute load at most half the logical cores);
  on a crowded one the number is listed as WARN with the load. CPU seconds for the same work grow up to about 1.8
  times here when 16 cores are shared by four lanes. The ratio "8 humans over a bots-only match, measured a minute
  apart" (under 2.6) gates always.

## Measured

Net suites through `tests/run_all.sh` on 19 Nov (WebRTC installed), this machine shared with three other lanes
(load average 15-40 on 16 cores). "Game bytes" are the netcode's own payload; the framing of the wire is listed
apart (WebSocket 2-8 bytes a message; WebRTC 28: SCTP chunk and header; TCP/IP and DTLS/UDP/IP not counted).

| What | 0 ms | 150 ms / +-20 ms / 2 %, WebRTC | the same, WebSocket |
|---|---|---|---|
| Round trip the client measures | 10-17 ms | 151-177 ms | 167-177 ms |
| Own-unit prediction error at the server's ack | p95 4-9 mm, p99 4-10 mm (Lighthouse p99 4-6 mm) | p95 0-2 mm | p95 0-4 mm |
| Largest visible snap; drawn vs corrected p95 | - | 0; 0 | 4.3-4.7 cm; 0 |
| Hit rate, lag comp on (stall-free / all) | - | 95.8-99.4 % / the same | 98.2-100 % / the same |
| Hit rate, lag comp off | - | 9.0-9.2 % | 5.7-7.8 % |
| Rewind asked p50 / p95; clamped | - | 250 / 270 ms; 2.3 % | 250 / 268 ms; 2.3 % |
| Shot to hit marker, p50 / p95 | - | 222-240 / 276 ms | 192-215 / 226 ms |
| Client game bytes down / up | 3.8 / 1.6 kB/s | 4.0 / 3.2 kB/s (firing every tick) | 4.0 / 3.2 kB/s |
| The same with framing | 4.5 / 3.3 kB/s (WebRTC) | 4.6 / 4.9 kB/s | 4.1 / 3.6 kB/s |
| Server CPU, 8 bots + 2 humans, real time | 0.15-0.20 vCPU (3.3 ms CPU a tick) | - | - |
| Server CPU, a whole bots match at full speed | 0.08-0.14 vCPU (1.3-2.3 ms a tick) | - | - |
| Server CPU, 8 humans + 2 bots, real time | 0.19-0.25 vCPU; 1.97 times the bots-only match | - | - |
| Through `wss://` (local TLS front) | RTT 32-49 ms, prediction p99 4-6 mm | - | - |

- Feature fairness (22 Nov, R1 and the server's checks in, WebSocket, a shared machine): net_lag's hit rate with lag
  compensation 98.2 % stall-free (without it 7.1 %); net_session green.
- The hit marker comes about one round trip plus up to two snapshot intervals after the shot; the shot itself
  (flash, tracer, recoil, sound) is drawn the same tick. The PRD's "hit feedback under 100 ms felt" is met by the
  local effects; the server's confirmation cannot come sooner than the round trip.
- Up over WebRTC is 4.9 kB/s with its 28 bytes of framing on 60 packets a second; the game's own bytes are
  3.2 kB/s. If the 4 kB/s target is meant with framing, two ticks per packet would bring WebRTC to about 4 kB/s for
  8 ms more input delay; not done.
- Server cost with eight humans was 0.27-0.40 vCPU on WebRTC before two changes: the server stepped over the two
  repeated commands in each packet instead of decoding them, and wrote to the sockets once a tick instead of once
  per packet. After them 0.19 vCPU on either wire at the same load (the netcode's own part of a tick: 1.3 ms
  commands, 0.5 ms packets in, 0.2 ms snapshots).
- Browser pages (net_web_check, 19 Nov, GREEN): two pages and the desktop client (150 ms line) seated, all three on
  WebRTC; a LAN-like plain-http page (with Chrome's switch) and a `wss://` page seated on the WebSocket; the
  plain-http page without the switch refused by the engine with its reason; all seats back to their bots after.
  The server with three humans: 0.22 vCPU. Headless pages must draw on the GPU (`--use-angle=vulkan`): drawn in
  software on a busy machine a page took over three minutes for its first frame and never joined.

## Offline

`tests/net_offline_baseline.json` holds the offline game's numbers recorded on the untouched base (lane commit
89f3956 = private repo 6385cd44): the first minute of seeds 1 and 2 (net_unit replays them on every run) and all six
seeded full matches plus the afk one (`tools/compare_offline_baseline.py <kept logs>` holds a full run against
them). `tools/record_offline_baseline.sh [logs]` re-records it on a tree without the change under test.

## Shared files touched (small seams, each commented)

| File | Hunk |
|---|---|
| `scripts/main.gd` | `NetBoot.attach(self)` at the end of `_ready` |
| `scripts/game_manager.gd` | `NetRole`; a client spawns nothing and runs no clock; a server seats bot "Pat" in the player's slot |
| `scripts/player.gd` | `net_driver`: online, the client's tick replaces `_physics_process` |
| `scripts/weapon_base.gd` | `ray_resolver` (the shot's ray) and `spread_rng` (the cone's draw); unset offline. Feature fairness: `ShotLine.through_gun` after the ray (R1) |
| `scripts/game_manager.gd` (feature fairness) | an idle human's unit (`NetGuard.META_IDLE`) gets no flag credit |
| `scripts/net/net_server.gd` (feature fairness) | `guard`: `admit` before each command (replaces the 3.0 m check), the connect gate, `forget` on drop, report rows |
| `tests/run_all.sh` | net suites; copies `addons/webrtc_native` into its scratch copy when installed |
| `tools/web_build.sh` | moves `addons/webrtc_native` aside during the web export |
| `export_presets.cfg` | `addons/webrtc_native/*` in the Web preset's exclude filter |
| `PRD_END_STATE.md` | section 6, rates: how the 200 ms cap counts |
| `.gitignore` | `addons/webrtc_native/`, `.webrtc_native.aside/` |

New: `scripts/net/*`, `tests/lib/net_case.gd`, `tests/lib/net_tls_proxy.py`, `tests/suites/net_*.gd`,
`tests/net_offline_baseline.json`, `tools/record_offline_baseline.sh`, `tools/compare_offline_baseline.py`,
`tools/fetch_webrtc.sh`, `tools/net_web_check.sh`. `scripts/sim/unit_state.gd` is used as it is (frozen contract;
not edited).

## Not done, and what it needs

1. ~~Hosting~~ and ~~the deploy~~: done 2026-11-20, see "Hosted". The LAN firewall step (step 2) is only for a test
   on the home network; it is not needed for online play.
2. **Web audio in a page with no click yet:** headless Chrome logged `createBuffer(2, 528000, 48000) failed` from
   Godot 4.3's web sample player when a sound played online before any click. A real player clicks first; not yet
   checked in a real browser.
3. **TURN** for WebRTC across home routers: a server or a paid relay; until then such players use the WebSocket.
4. **A phone on plain http** (iPhone, or Chrome without the flag): needs https for the page (a tunnel, or a
   certificate on the laptop).
5. Online polish: the HUD still speaks as a Bluejacket (a red player's flag news and colours are the blue side's);
   the pause menu pauses the client's own world while the match goes on; no lobby, no matchmaking, no party link.
6. The 8-human private test of the exit criterion (people, not pilots). Eight scripted clients are measured.

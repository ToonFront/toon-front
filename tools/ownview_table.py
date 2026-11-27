#!/usr/bin/env python3
"""Own view table (feature ownview): reads the OWN lines of tests/suites/ownview.gd (run with lines=1) and prints
the worst numbers per body x state (over the six cameras and three screens), the worst state of each body, and the
`targets=` argument for tools/snapshot_ownview.gd (the worst frame of each body, plus ADS and the cart driver).

  python3 tools/ownview_table.py <log> [<log> ...] [--json out.json] [--metric box|ring|screen]
"""
import json
import re
import sys

CORE = {"stand", "run", "ads", "sidearm", "sidearm_ads"}
MOVES = {"roll", "mantle"}
LINE = re.compile(r"^OWN body=(\S+) state=(\S+) cam=(\S+) ran=(\d+)/(\d+) \| (.*)$")
PART = re.compile(r"(\S+) box=([\d.]+) body=([\d.]+) prop=([\d.]+) gun=([\d.]+) ring=([\d.]+) screen=([\d.]+) fb=(-?\d+) fr=(-?\d+)")


def read(paths):
    rows = {}
    for path in paths:
        for line in open(path, errors="replace"):
            m = LINE.match(line.strip())
            if not m:
                continue
            body, state, cam = m.group(1), m.group(2), m.group(3)
            for part in m.group(6).split(" | "):
                p = PART.match(part.strip())
                if not p:
                    continue
                aspect = p.group(1)
                rec = {"box": float(p.group(2)), "body": float(p.group(3)), "prop": float(p.group(4)),
                       "gun": float(p.group(5)), "ring": float(p.group(6)), "screen": float(p.group(7)),
                       "fb": int(p.group(8)), "fr": int(p.group(9)), "ran": int(m.group(4))}
                rows.setdefault(body, {}).setdefault(state, {})[(cam, aspect)] = rec
    return rows


def worst(cells):
    box_key = max(cells, key=lambda k: cells[k]["box"])
    ring_key = min(cells, key=lambda k: cells[k]["ring"])
    scr_key = max(cells, key=lambda k: cells[k]["screen"])
    return {"box": cells[box_key]["box"], "box_at": box_key, "box_frame": cells[box_key]["fb"],
            "box_parts": [cells[box_key][k] for k in ("body", "prop", "gun")],
            "ring": cells[ring_key]["ring"], "ring_at": ring_key, "screen": cells[scr_key]["screen"],
            "screen_at": scr_key}


def over(state, w):
    bad = []
    if w["box"] > (0.05 if state in CORE else 0.12):
        bad.append("box")
    if state not in MOVES and w["ring"] < 4.0:
        bad.append("ring")
    if w["screen"] > 0.14:
        bad.append("screen")
    return bad


def main():
    args = sys.argv[1:]
    out_json = None
    if "--json" in args:
        i = args.index("--json")
        out_json = args[i + 1]
        del args[i:i + 2]
    rows = read(args)
    bodies = sorted(rows)
    states = []
    for b in bodies:
        for s in rows[b]:
            if s not in states:
                states.append(s)
    table = {b: {s: worst(rows[b][s]) for s in rows[b]} for b in bodies}
    short = {b: b.replace("marine_", "M.").replace("smuggler_", "S.") for b in bodies}
    print("AIM BOX % (worst over 6 cameras x 3 screens); * = over its bar; ring hit (< 4 %) marked r")
    print("%-12s" % "state" + "".join("%11s" % short[b] for b in bodies))
    for s in states:
        cells = []
        for b in bodies:
            w = table[b].get(s)
            if not w:
                cells.append("%11s" % "-")
                continue
            bad = over(s, w)
            mark = ("*" if "box" in bad else " ") + ("r" if w["ring"] < 4.0 else " ")
            cells.append("%9.1f%s" % (w["box"] * 100, mark))
        print("%-12s" % s + "".join(cells))
    print("RING min % of screen height (worst state)    SCREEN max %")
    targets = []
    for b in bodies:
        ws = table[b]
        ring_s = min(ws, key=lambda s: ws[s]["ring"])
        scr_s = max(ws, key=lambda s: ws[s]["screen"])
        box_s = max(ws, key=lambda s: ws[s]["box"])
        fails = sum(1 for s in ws if over(s, ws[s]))
        w = ws[box_s]
        print("%-18s ring %5.2f (%s %s)  screen %4.1f (%s %s)  worst box %4.1f %s %s [body %.1f prop %.1f gun %.1f]  states over: %d/%d" % (
            b, ws[ring_s]["ring"], ring_s, "/".join(ws[ring_s]["ring_at"]), ws[scr_s]["screen"] * 100, scr_s,
            "/".join(ws[scr_s]["screen_at"]), w["box"] * 100, box_s, "/".join(w["box_at"]),
            w["box_parts"][0] * 100, w["box_parts"][1] * 100, w["box_parts"][2] * 100, fails, len(ws)))
        faction, role = b.split("_", 1)
        # the tile: the worst state of the body on the 16:9 screen (the sheet's tiles are 16:9)
        cells16 = {s: {k: v for k, v in rows[b][s].items() if k[1] == "16:9"} for s in rows[b]}
        tile_s = max(cells16, key=lambda s: max(c["box"] for c in cells16[s].values()))
        cam = max(cells16[tile_s], key=lambda k: cells16[tile_s][k]["box"])
        targets.append("%s:%s:%s:%s:%d" % (faction, role, tile_s, cam[0], cells16[tile_s][cam]["fb"]))
        if role == "boarder":
            for extra in ("ads", "cart_driver"):
                if extra in cells16:
                    k = max(cells16[extra], key=lambda kk: cells16[extra][kk]["box"])
                    targets.append("%s:%s:%s:%s:%d" % (faction, role, extra, k[0], cells16[extra][k]["fb"]))
    print("TARGETS " + ";".join(targets))
    if out_json:
        json.dump({b: {s: {k: (list(v) if isinstance(v, tuple) else v) for k, v in w.items()} for s, w in ws.items()}
                   for b, ws in table.items()}, open(out_json, "w"), indent=1)


if __name__ == "__main__":
    main()

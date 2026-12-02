#!/usr/bin/env python3
"""Profile overlay: adds timers to a SNAPSHOT of the tree (never the working tree).

usage: tools/perf/prof_overlay.py <snapshot dir> [--lean]

--lean: the honest bar-1 build. Only the top-level pp:/pr: timers (one pair a node a frame) and the brain's one move
section b:move; no nested b: sections, no timed brain functions, no b:move_and_slide. Read bar 1 as pp:bot_brain
(the whole brain step, its move included). The full build's nested timers inflated every section at 4x.

- every top-level _physics_process / _process of scripts/**.gd is timed under pp:<file> / pr:<file> (inclusive);
- the bot brain's step is split into sections b:* (see BRAIN_LINES, BRAIN_FUNCS);
- an autoload prints a "[prof]" line every 5 s (tools/perf/prof/prof_probe.gd.txt); tools/perf/prof_read.mjs reads them.
The timers change no outcome: same seed, same match. They cost a little time themselves (about 2 timer calls a section).
"""
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1]).resolve()
LEAN = "--lean" in sys.argv[2:]
assert (root / "project.godot").exists(), "not a project tree"
assert ".runs" in root.parts, "refusing: the overlay goes on a snapshot under .runs/, never on the working tree"
src = pathlib.Path(__file__).resolve().parent / "prof"
dst = root / "scripts" / "botcost_prof"
dst.mkdir(parents=True, exist_ok=True)
(dst / "bot_prof.gd").write_text((src / "bot_prof.gd.txt").read_text())
(dst / "prof_probe.gd").write_text((src / "prof_probe.gd.txt").read_text())
(root / "tools" / "perf" / "brain_native.gd").write_text((src / "brain_native.gd.txt").read_text())

proj = root / "project.godot"
text = proj.read_text()
assert "[autoload]\n" in text
proj.write_text(text.replace("[autoload]\n", '[autoload]\n\nBotProfProbe="*res://scripts/botcost_prof/prof_probe.gd"\n', 1))

HOOK = re.compile(r"^func (_physics_process|_process)\(([^)]*)\)([^:]*):", re.M)
done = 0
for path in sorted((root / "scripts").rglob("*.gd")):
    if dst in path.parents:
        continue
    code = path.read_text()
    tail = []
    def swap(m):
        if "bool" in m.group(3):  # a MainLoop script: its _process returns bool; left alone
            return m.group(0)
        kind = "pp" if m.group(1) == "_physics_process" else "pr"
        key = "%s:%s" % (kind, path.stem)
        tail.append("\nfunc %s(__d: float) -> void:\n\tvar __t := Time.get_ticks_usec()\n\t__%s(__d)\n\tBotProf.add(&\"%s\", __t)\n" % (m.group(1), kind, key))
        return "func __%s(%s)%s:" % (kind, m.group(2), m.group(3))
    new = HOOK.sub(swap, code)
    if not tail:
        continue
    new = new.replace("super._physics_process(", "super.__pp(").replace("super._process(", "super.__pr(")
    path.write_text(new.rstrip("\n") + "\n" + "".join(tail))
    done += 1

# the bot brain's sections: a whole statement line -> a timed line
BRAIN_LINES = {
    "bot_character.process_abilities_and_buffs(delta)": "abil",
    "RoleBot.tick(self, delta)": "role_tick",
    "BotPinNet.watch(self)": "pin_watch",
    "BotArms.aim_pitch(self)": "aim_pitch",
    "var seen := pick_target()": "pick_target",  # the base
    "var seen := _look()": "pick_target",  # lane botcost: the scan every 4th step (the same key, to compare)
    "BotCrouch.move(self, delta)": "move",
    "BotUnwedge.watch(self, delta)": "unwedge",
    "_tick_timers(delta)": "timers",
}
# whole functions of the brain, timed inclusive
BRAIN_FUNCS = ["_sight_clear", "_notices", "_separation", "execute_combat", "execute_navigate", "_execute_hold",
               "_follow_route", "_execute_take_cover", "evaluate_and_pick_flag"]
# every unit's move_and_slide alone (the brain's "move" section holds it), and the slide collisions it reports
body = root / "scripts" / "base_character.gd"
code = body.read_text()
import re
MOVE = re.compile(r"\n\t(move_and_slide\(\)|BotCost\.slide\(self\))[^\n]*\n") # the base's call, or the lane's (scripts/botcost/bot_cost.gd)
assert len(MOVE.findall(code)) == 1
if not LEAN:
    body.write_text(MOVE.sub(lambda m: "\n\tvar __t_m := Time.get_ticks_usec()\n\t" + m.group(1) + "\n\tBotProf.add(&\"b:move_and_slide\", __t_m)\n\tBotProf.us[&\"b:slide_hits_x1000\"] = int(BotProf.us.get(&\"b:slide_hits_x1000\", 0)) + get_slide_collision_count() * 1000000\n\tBotProf.n[&\"b:slide_hits_x1000\"] = 1\n", code, count=1))

brain = root / "scripts" / "bot_brain.gd"
lines = brain.read_text().split("\n")
out = []
hit = set()
for line in lines:
    body = line.strip()
    indent = line[: len(line) - len(line.lstrip("\t"))]
    stmt = body.split(" # ")[0].strip()
    if LEAN and not (stmt in BRAIN_LINES and BRAIN_LINES[stmt] == "move" and indent == "\t"):
        out.append(line)
    elif stmt in BRAIN_LINES and indent == "\t":
        k = BRAIN_LINES[stmt]
        hit.add(k)
        out.append("%svar __t_%s := Time.get_ticks_usec()" % (indent, k))
        out.append(line)
        out.append("%sBotProf.add(&\"b:%s\", __t_%s)" % (indent, k, k))
    elif stmt.startswith("weapon.process_weapon(") and indent == "\t\t":
        hit.add("weapon")
        out.append("%svar __t_w := Time.get_ticks_usec()" % indent)
        out.append(line)
        out.append("%sBotProf.add(&\"b:weapon\", __t_w)" % indent)
    elif stmt.startswith("if SiegeHooks.think(self, seen, delta): return") and indent == "\t":
        hit.add("hooks")
        out.append("\tvar __t_h := Time.get_ticks_usec()")
        out.append("\tvar __r_h: bool = SiegeHooks.think(self, seen, delta)")
        out.append("\tBotProf.add(&\"b:siege_hook\", __t_h)")
        out.append("\tif __r_h: return")
    elif stmt.startswith("if RideHooks.think(self, seen, delta):") and indent == "\t":
        hit.add("ride")
        out.append("\tvar __t_r := Time.get_ticks_usec()")
        out.append("\tvar __r_r: bool = RideHooks.think(self, seen, delta)")
        out.append("\tBotProf.add(&\"b:ride_hook\", __t_r)")
        out.append("\tif __r_r:")
    else:
        out.append(line)
code = "\n".join(out)
missing = set(BRAIN_LINES.values()) | {"weapon", "hooks", "ride"}
missing -= hit
if LEAN:
    missing = {"move"} - hit
tail = []
for name in ([] if LEAN else BRAIN_FUNCS):
    m = re.search(r"^func %s\(([^)]*)\)\s*->\s*([A-Za-z0-9_.]+)\s*:" % re.escape(name), code, re.M)
    if not m:
        missing.add(name)
        continue
    args, ret = m.group(1), m.group(2)
    names = ", ".join(a.split(":")[0].split("=")[0].strip() for a in args.split(",") if a.strip())
    code = code[: m.start()] + "func __w%s(%s) -> %s:" % (name, args, ret) + code[m.end():]
    if ret == "void":
        tail.append("\nfunc %s(%s) -> void:\n\tvar __t := Time.get_ticks_usec()\n\t__w%s(%s)\n\tBotProf.add(&\"b:%s\", __t)\n" % (name, args, name, names, name))
    else:
        tail.append("\nfunc %s(%s) -> %s:\n\tvar __t := Time.get_ticks_usec()\n\tvar __r: %s = __w%s(%s)\n\tBotProf.add(&\"b:%s\", __t)\n\treturn __r\n" % (name, args, ret, ret, name, names, name))
brain.write_text(code.rstrip("\n") + "\n" + "".join(tail))
print("prof_overlay: %d scripts timed; brain sections not found: %s" % (done, sorted(missing) or "none"))

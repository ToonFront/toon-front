"""The private repo's merge_mixamo.py with five more clips (feature clips, 2026-11-23). It does not edit that script: it reads it,
adds clips to its CLIPS table and runs it with one hook after each clip's import that trims the clip, centres a
one-shot over the feet and, for a character whose new clips come from a newer Mixamo rig, moves each clip onto the
rig the GLB was merged from (a retarget).

usage: blender -b --factory-startup --python merge_clips.py -- <name> <out.glb> [debug_png_stem]
  name: marine | smuggler. Sources: $TF_PIPELINE (default: the private repo's tools/character_pipeline)/build/<name>/ for
  the mesh, the rig and the 7 old clips; build/clips/<name>/<clip>.fbx for the 5 new ones (clips.json).

The windows below were picked by a scan of every frame pair for the worst LOCAL bone turn between the window's first
and last frame (the seam the merge closes and the clips suite checks; lane .runs/probe/scan.py), then by eye:
  drive    frames 74..149 of 1..150 (2.50 s): hands on the wheel, a loop, seam 1.9 deg
  victory  frames 79..139 of 1..256 (2.00 s): both hands over the head in every frame, a loop, seam 9.5 deg
  carry    frames 2..42 of 1..42 (1.33 s): the in-place walk, a loop, seam 8.7 deg (1..42: 12.0 deg)
  revive   frames 16..61 of 1..259, forward then back (3.00 s): the kneel and reach, before the CPR (frames 91..221 bend
           the head to the ground over the victim and read as medical; GAME_DESIGN 4, "nobody dies"). 16 and 61 are
           the two lowest points of the lean (head 0.79 / 0.78 m), so the bounce turns where the motion turns anyway
  cheer    the whole clip (2.90 s), one shot
Feature install (2026-11-24), five one-shots a role's tool or a KO plays (by the same scan, lane .runs/scan.log):
  grapnel  the whole throw (2.20 s): rest to rest, seam 0.0 deg
  spyglass frames 8..53, forward then back (3.00 s): the hand rises to the brow, holds, comes down (the reverse rise)
  stew     frames 165..250 of 1..408 (2.83 s): upright, bends to the pot, back up, shakes (seam 29 deg: a one-shot)
  sandbag  frames 101..236 of 1..311 (4.50 s; the game plays it at 1.5x, 3.0 s): bend, set down at the bottom, rise
  sent_packing frames 2..66 of 1..129 (2.13 s): the dizzy sway as a loop, seam 2.8 deg
"""
import math
import os
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Quaternion, Vector

P = Path(os.environ.get("TF_PIPELINE", "tools/character_pipeline"))
args = sys.argv[sys.argv.index("--") + 1:]
NAME, OUT = args[0], Path(args[1]).resolve()
DEBUG = Path(args[2]).resolve() if len(args) > 2 else None
NEW = P / "build" / "clips" / NAME
# game clip -> (loops, first frame, last frame, bounce); None keeps the whole clip; bounce plays the window forward then
# back (a seamless loop for a window whose two ends are both turning points of the motion)
EXTRA = {
    "revive": (True, 16, 61, True),
    "carry": (True, 2, 42, False),
    "drive": (True, 74, 149, False),
    "cheer": (False, None, None, False),
    "victory": (True, 79, 139, False),
    # feature install (2026-11-24): the five tool and charm clips, downloaded on the marine's rig only (clips.json); the
    # smuggler retargets the same downloads (by bone name, from each rig's own T-pose: retarget() below)
    "grapnel": (False, None, None, False),
    "spyglass": (False, 8, 53, True),
    "stew": (False, 165, 250, False),
    "sandbag": (False, 101, 236, False),
    "sent_packing": (True, 2, 66, False),
}
# feature clips2 (2026-11-24): six clips downloaded on 2026-11-15 on the SAME rig as the 7 old clips, from each
# character's own build/<name>/mixamo/clips/, merged plain (no retarget) so they blend with walk, back and idle. The
# four diagonals loop (the private repo merge removes their travel, as walk's); the two turns are one-shots whose hips turn
# the hook takes out (derotate below): the game scrubs them by the body's yaw.
PLAIN = {
    "walk_l": "run forward left",
    "walk_r": "run forward right",
    "back_l": "run backward left",
    "back_r": "run backward right",
    "turn_l": "turn 90 left",
    "turn_r": "turn 90 right",
}
TURNS = ("turn_l", "turn_r")
# feature clips2 (2026-11-24, items 1, 2, 4, 5): six one-shots from the 2026-11-24 downloads on the re-uploaded marine
# (P/build/clips/marine/, clips.json), retargeted onto both shipped rigs like the role clips. Windows by frame scan
# (lane .runs/probe/frames.py) and a LOOK (.runs/look/w/sheet1-4.png):
#   roll      roll_f "Dive Roll" frames 18..57 of 1..72 (1.30 s; the game's roll is 0.4 s: CharacterVisual plays it at
#             3.25x): crouched into the dive, over the shoulders, back to a crouch. Its 305 cm of travel is cut (the
#             game moves the body). The downloaded dodges (roll_r/roll_l/roll_b) are lean-dodges in place, unarmed:
#             under a 3.5 m slide a lean reads as the slide the roll is meant to hide, so they are not shipped; the
#             roll is turned toward the move (scripts/clips/roll_clips.gd)
#   death_fwd "Death From The Back" frames 1..78 (2.57 s): the arch from the hit, the fall forward, the heels kick
#             up and come down (frame 61 still has the legs up: a held last frame must lie flat)
#   death_r   "Death From Right" frames 1..58 (1.90 s): the lurch, the crumple, on its side at rest; death_l its mirror
#             The deaths start where the body stands (no centring: that would pop it sideways at the kill) and keep
#             half their hips travel (death_r's 0.75 m sideways, death_fwd's 1 m forward), so the drawn fall reaches
#             half as far into a wall while the feet slide only half as much.
#   defeated  "Defeated" frames 28..57 of 1..203 (0.97 s): fists shake, then the slump it holds (a still pose at its end)
#   mantle    "Climbing" frames 13..52 of 1..69 (1.30 s; the game's mantle is 0.35 s): crouch, push up, lean over with
#             a leg swung up. Its 0.75 m sideways and 0.32 m forward travel is cut (the game lifts and moves the body)
#   death_back "Falling Back Death" is not shipped: a kill from the front keeps today's death (the brief).
RENAME = {"roll": "roll_f"}   # game clip -> download stem
STRIP = {"roll": 0.0, "mantle": 0.0, "death_fwd": 0.5, "death_r": 0.5, "death_l": 0.5}   # hips travel kept
EXTRA.update({
    "roll": (False, 18, 57, False),
    "death_fwd": (False, 1, 78, False),
    "death_r": (False, 1, 58, False),
    "death_l": (False, 1, 58, False),
    "defeated": (False, 28, 57, False),
    "mantle": (False, 13, 52, False),
})
for _name in PLAIN:
    EXTRA[_name] = (_name not in TURNS, None, None, False)
for _whole in filter(None, os.environ.get("MERGE_CLIPS_WHOLE", "").split(",")):   # a look at a whole download
    EXTRA[_whole] = (False, None, None, False)
# Every clip download rests in a T-pose; the GLB's rig (character.fbx) rests in the A-pose of the uploaded mesh. The
# private repo merge copies each bone's pose values (its turn away from ITS rest) from the download onto the rig, so a clip
# lands turned by the two rests' difference (arms about 50 deg lower: victory's hands under the head, not over it).
# The old clips shipped that way (2026-11-15) and stay byte-identical; the new clips are retargeted: each bone takes
# the download's armature-space turn away from the T-pose (the old rig's T-pose: its old clips' download), laid onto
# the same bone of the shipped rig. The marine was rigged again on Mixamo on 2026-11-23 (rolls up to 113 deg off at
# the hands); measuring the turn from each rig's own T-pose takes that out too.
TPOSE_FROM = {name: P / "build" / name / "mixamo" / "clips" / "idle aiming.fbx" for name in ("marine", "smuggler")}

src = (P / "merge_mixamo.py").read_text()


def inject(text: str, anchor: str, extra: str) -> str:
    if text.count(anchor) != 1:
        sys.exit(f"MERGE_CLIPS the private repo script changed: anchor not found once: {anchor!r}")
    return text.replace(anchor, anchor + extra)


src = inject(src, "FPS = 30\n", "CLIPS.update(__extra__)\n")
src = inject(src, "    action = donor.animation_data.action\n", "    __hook__(name, donor, action)\n")


def keyed(fc):
    return [(kp.co.x, kp.co.y) for kp in fc.keyframe_points]


def rewrite(fc, pairs):
    fc.keyframe_points.clear()
    fc.keyframe_points.add(len(pairs))
    for kp, (x, y) in zip(fc.keyframe_points, pairs):
        kp.co = (x, y)
        kp.interpolation = "LINEAR"
    fc.update()


def trim(curves, lo, hi, start, bounce):
    """Keep frames lo..hi and move them to start at the clip's old first frame; bounce appends the window backwards."""
    for fc in curves:
        keep = [(x - lo + start, y) for x, y in keyed(fc) if lo - 0.01 <= x <= hi + 0.01]
        if bounce:
            span = hi - lo
            keep += [(start + 2 * span - (x - start), y) for x, y in reversed(keep[:-1])]
        rewrite(fc, keep)


def bone_curves(curves, prefix):
    out = {}
    for fc in curves:
        if fc.data_path.startswith("pose.bones["):
            bone = fc.data_path.split('"')[1]
            out.setdefault((bone, fc.data_path.rsplit(".", 1)[1]), {})[fc.array_index] = fc
    return out


def rests(arm):
    return {b.name: b.matrix_local.copy() for b in arm.data.bones}


_old_rest = {}


def old_rest(path):
    if path not in _old_rest:
        before = set(bpy.data.objects)
        actions = set(bpy.data.actions)
        bpy.ops.import_scene.fbx(filepath=str(path))
        new = [ob for ob in bpy.data.objects if ob not in before]
        arm = next(ob for ob in new if ob.type == "ARMATURE")
        _old_rest[path] = (rests(arm), arm.matrix_world.copy(), {b.name: b.parent.name if b.parent else None for b in arm.data.bones})
        for ob in new:
            bpy.data.objects.remove(ob)
        for a in set(bpy.data.actions) - actions:
            bpy.data.actions.remove(a)
    return _old_rest[path]


def rot(m):
    """The rotation of a matrix that may carry a scale (a Mixamo download is scaled to centimetres)"""
    return m.to_3x3().normalized().to_quaternion()


def retarget(donor, action, curves, path, scene, rig, cm_to_m):
    """Pose values for the shipped rig that draw the download's pose. Per bone: its armature-space turn away from the
    download's T-pose rest, laid onto the old rig's T-pose (`path`), is the bone's orientation; the rig's own rest
    (A-pose) turns that into pose values. The hips' path is scaled by the two rigs' hip heights. Every frame, linear."""
    old, old_world, parent = old_rest(path)
    new = rests(donor)
    rig_rest = {b.name: rot(rig.matrix_world @ b.matrix_local) for b in rig.data.bones}
    rig_par = {b.name: b.parent.name if b.parent else None for b in rig.data.bones}
    hips = next(n for n in new if n.endswith("Hips"))
    hips_rest_m = rig.matrix_world @ rig.data.bones[hips].matrix_local
    ratio = hips_rest_m.translation.z / (donor.matrix_world @ new[hips]).translation.z
    # the download's T-pose bone frame -> the old rig's T-pose bone frame (a constant per bone)
    fix = {b: rot(donor.matrix_world @ new[b]).inverted() @ rot(old_world @ old[b])
           for b in new if b in old and b in rig_rest}
    by = bone_curves(curves, "")
    start, end = (int(round(v)) for v in action.frame_range)
    frames = list(range(start, end + 1))
    poses = []
    for f in frames:
        scene.frame_set(f)
        poses.append({pb.name: donor.matrix_world @ pb.matrix for pb in donor.pose.bones})
    out = {}
    for b in fix:
        rows_q, rows_t, prev = [], [], None
        for pose in poses:
            want = rot(pose[b]) @ fix[b]
            p = rig_par[b]
            if p in fix:
                rel = rig_rest[p].inverted() @ rig_rest[b]
                local = rel.inverted() @ (rot(pose[p]) @ fix[p]).inverted() @ want
                loc = (0.0, 0.0, 0.0)
            else:
                m = Matrix.Translation(pose[b].translation * ratio) @ want.to_matrix().to_4x4()
                local_m = hips_rest_m.inverted() @ m
                local = rot(local_m)
                loc = tuple(v / cm_to_m for v in local_m.translation)   # the merge scales locations by cm_to_m next
            local.normalize()
            if prev is not None and prev.dot(local) < 0:
                local.negate()
            prev = local
            rows_q.append(tuple(local))
            rows_t.append(loc)
        out[b] = (rows_q, rows_t)
    rotated = 0
    for (bone, kind), axes in by.items():
        if bone not in out:
            continue
        rows_q, rows_t = out[bone]
        if kind == "rotation_quaternion":
            for i, fc in axes.items():
                rewrite(fc, [(f, r[i]) for f, r in zip(frames, rows_q)])
                rotated += 1
        elif kind == "location":
            for i, fc in axes.items():
                rewrite(fc, [(f, r[i]) for f, r in zip(frames, rows_t)])
    missed = [bone for (bone, kind) in by if kind == "rotation_quaternion" and bone not in out]
    if missed or not rotated:
        sys.exit(f"MERGE_CLIPS retarget: {rotated} curves turned, bones the rigs do not share: {missed}")
    return ratio


def centre(curves, hips_rest, prefix):
    """A one-shot's hips stand over the feet: remove the clip's mean sideways offset (armature x, y)."""
    path = f'pose.bones["{prefix}Hips"].location'
    axes = sorted((fc for fc in curves if fc.data_path == path), key=lambda fc: fc.array_index)
    rows = list(zip(*[keyed(fc) for fc in axes]))
    world = [hips_rest @ Vector([y for _, y in row]) for row in rows]
    mean = sum(world, Vector()) / len(world)
    mean.z = 0.0
    back = hips_rest.inverted()
    for i, fc in enumerate(axes):
        rewrite(fc, [(row[i][0], (back @ (w - mean))[i]) for row, w in zip(rows, world)])
    return mean.length


def strip(curves, hips_rest, prefix, keep):
    """The hips start over the rig's own rest spot and keep `keep` of their sideways travel (armature x, y) after the
    first frame: 0 cuts it (the game moves the body), 0.5 halves it. Height (z) is kept. Returns the travel cut, m."""
    path = f'pose.bones["{prefix}Hips"].location'
    axes = sorted((fc for fc in curves if fc.data_path == path), key=lambda fc: fc.array_index)
    rows = list(zip(*[keyed(fc) for fc in axes]))
    world = [hips_rest @ Vector([y for _, y in row]) for row in rows]
    home = hips_rest @ Vector((0.0, 0.0, 0.0))
    out = []
    for w in world:
        d = (w - world[0]) * keep
        out.append(Vector((home.x + d.x, home.y + d.y, w.z)))
    back = hips_rest.inverted()
    for i, fc in enumerate(axes):
        rewrite(fc, [(row[i][0], (back @ o)[i]) for row, o in zip(rows, out)])
    far = max(((w - world[0]).to_2d().length for w in world), default=0.0)
    return far * (1.0 - keep)


def derotate(donor, curves, prefix):
    """A turn in place steps round while its hips turn about 90 deg. Take the hips' turn about the vertical out of
    every frame (their rotation, and their offset about the armature's origin) and retime the clip so the turn taken
    out grows linearly with time: the game turns the body itself and scrubs the clip by the body's yaw (clip time =
    yaw / turn * length), so the planted foot keeps its spot on the ground. Returns the turn taken out, in degrees."""
    rest = g["hips_rest"]   # the shipped rig's hips rest: the private repo merge's armature space, z up (the donor's is y up)
    back = rest.inverted()
    groups = {}
    for fc in curves:
        groups.setdefault(fc.data_path, []).append(fc)
    for group in groups.values():
        group.sort(key=lambda fc: fc.array_index)
    rot = groups[f'pose.bones["{prefix}Hips"].rotation_quaternion']
    loc = groups[f'pose.bones["{prefix}Hips"].location']
    lo = int(round(min(fc.keyframe_points[0].co.x for fc in curves if fc.keyframe_points)))
    hi = int(round(max(fc.keyframe_points[-1].co.x for fc in curves if fc.keyframe_points)))
    side = back @ Vector((1.0, 0.0, 0.0))   # the hips' left-right axis, in the bone's own space

    def heading(t):
        v = rest @ (Quaternion([fc.evaluate(t) for fc in rot]).to_matrix() @ side)
        return math.atan2(v.y, v.x)

    yaw, prev = [0.0], heading(lo)
    for f in range(lo + 1, hi + 1):   # unwrapped, from the first frame
        h = heading(f)
        yaw.append(yaw[-1] + (h - prev + math.pi) % (2.0 * math.pi) - math.pi)
        prev = h
    sign = 1.0 if yaw[-1] >= 0.0 else -1.0
    mono = []   # a turn that wobbles back holds its furthest turn: the retime needs a rising curve
    for y in yaw:
        mono.append(max(sign * y, mono[-1] if mono else 0.0))
    total, n = mono[-1], hi - lo
    times = []
    for k in range(n + 1):   # the source time at which the turn reaches total * k / n
        want = total * k / n
        i = next((j for j in range(1, len(mono)) if mono[j] >= want), len(mono) - 1)
        span = mono[i] - mono[i - 1]
        times.append(lo + i - 1 + ((want - mono[i - 1]) / span if span > 1e-9 else 1.0))
    times[0] = float(lo)
    values = {id(fc): [fc.evaluate(t) for t in times] for fc in curves}
    last = None
    for k in range(n + 1):
        turn = Matrix.Rotation(-sign * total * k / n, 3, "Z")
        q = (back @ turn @ rest @ Quaternion([values[id(fc)][k] for fc in rot]).to_matrix()).to_quaternion()
        if last is not None and q.dot(last) < 0.0:
            q.negate()   # q and -q are one turn: stay on one side so the keys interpolate the short way
        last = q
        offset = back @ turn @ rest @ Vector([values[id(fc)][k] for fc in loc])
        for i, fc in enumerate(rot):
            values[id(fc)][k] = q[i]
        for i, fc in enumerate(loc):
            values[id(fc)][k] = offset[i]
    for fc in curves:
        if fc.keyframe_points:
            rewrite(fc, [(lo + k, values[id(fc)][k]) for k in range(n + 1)])
    return math.degrees(sign * total)


g = {"__name__": "__main__"}


def hook(name, donor, action):
    if name not in EXTRA:
        return
    loops, lo, hi, bounce = EXTRA[name]
    curves = g["fcurves_of"](action)
    start = int(round(action.frame_range[0]))
    note = []
    if lo is not None:
        trim(curves, lo, hi, start, bounce)
        note.append(f"frames {lo}..{hi}" + (" and back" if bounce else ""))
    if name in TURNS:
        note.append(f"hips turn {derotate(donor, curves, g['PREFIX']):.1f} deg taken out, retimed linear in the turn")
    if name in PLAIN:
        note.append("plain: downloaded on the shipped rig")
    elif not os.environ.get("MERGE_CLIPS_NO_RETARGET"):   # the env: a fail-first build
        ratio = retarget(donor, action, curves, TPOSE_FROM[NAME], g["scene"], g["rig"], g["cm_to_m"])
        note.append(f"retargeted from its T-pose onto the shipped rig (hips x{ratio:.3f})")
    if name in STRIP:
        cut = strip(curves, g["hips_rest"], g["PREFIX"], STRIP[name])
        note.append(f"hips travel cut by {cut / 100:.2f} m (kept {STRIP[name]:.0%})")
    elif not loops and name not in TURNS:   # a turn keeps its hips: centring would slide the planted foot round
        moved = centre(curves, g["hips_rest"], g["PREFIX"])
        note.append(f"hips centred by {moved / 100:.2f} m")
    print(f"MERGE_CLIPS {NAME} {name}: " + ", ".join(note or ["as downloaded"]))


# a clip downloaded on one rig only is read from the marine's folder (the retarget moves it onto this rig)
g["__extra__"] = {name: (str((NEW if (NEW / f"{RENAME.get(name, name)}.fbx").exists() else P / "build" / "clips" / "marine")
                              / RENAME.get(name, name)), row[0]) for name, row in EXTRA.items()}
g["__extra__"].update({name: (stem, EXTRA[name][0]) for name, stem in PLAIN.items()})   # clips_dir / stem
g["__hook__"] = hook
build = P / "build" / NAME
sys.argv = [sys.argv[0], "--", str(build / "clean.glb"), str(build / "mixamo" / "character.fbx"), str(build / "mixamo" / "clips"),
            str(OUT)] + ([str(DEBUG)] if DEBUG else [])
exec(compile(src, str(P / "merge_mixamo.py"), "exec"), g)

#!/usr/bin/env python3
"""The kill confirm's LOOK sheet (lane killmark), from the frames tools/killmark_sheet.gd took.

    python3 tools/killmark_sheet.py <dir with desktop_*.png and portrait_*.png> [out.png]

For each screen it lays out the four states (hit, headshot, kill, killing headshot) as whole frames and as a
crop round the crosshair, and measures the markers on the pixels: a marker pixel is one that changed between the
frame before the event and the shot, sorted by its colour (gold = the kill confirm, red = the head X, white = the
body X). It prints the numbers and writes them under the frames.
"""
import colorsys
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

STATES = [("hit", "hit"), ("headshot", "headshot"), ("kill", "kill"), ("kill_headshot", "killing headshot")]
CHANGED = 36  # a channel moved by more than this: a marker pixel, not the idle sway of the scene
DIAG_DEG = 15.0  # the suite's own measure: stroke within 15 deg of a diagonal
BASE_W, BASE_H = 1280.0, 720.0  # project.godot: stretch mode canvas_items, aspect expand
HEAD_X_REACH = 23.0 * 1.5  # hit_marker.gd: HEAD_OUTER * HEAD_POP, canvas px: no X pixel lies further from the centre


def x_reach(w: int, h: int) -> float:
    """The head X's furthest reach in screen px, plus 3 px for its outline: an X pixel is looked for only inside it
    (the foe in the sights has a red outline of its own, a few px away)."""
    return HEAD_X_REACH * min(w / BASE_W, h / BASE_H) + 3.0


def load(d: Path, tag: str, state: str):
    a = np.asarray(Image.open(d / f"{tag}_{state}_before.png").convert("RGB")).astype(np.int16)
    b = np.asarray(Image.open(d / f"{tag}_{state}.png").convert("RGB")).astype(np.int16)
    return a, b


def hsv(rgb: np.ndarray):
    f = rgb.astype(np.float64) / 255.0
    mx, mn = f.max(axis=2), f.min(axis=2)
    span = mx - mn
    safe = np.where(span == 0, 1.0, span)
    r, g, b = f[..., 0], f[..., 1], f[..., 2]
    hue = np.where(mx == r, ((g - b) / safe) % 6.0, np.where(mx == g, (b - r) / safe + 2.0, (r - g) / safe + 4.0)) * 60.0
    hue = np.where(span == 0, 0.0, hue)
    sat = np.where(mx == 0, 0.0, span / np.where(mx == 0, 1.0, mx))
    return hue, sat, mx


def masks(before: np.ndarray, shot: np.ndarray):
    """The changed pixels of the shot, by colour, plus the offsets of every pixel from the screen centre."""
    h, w, _ = shot.shape
    changed = np.abs(shot - before).max(axis=2) > CHANGED
    hue, sat, val = hsv(shot)
    gold = changed & (hue >= 30) & (hue <= 66) & (sat > 0.45) & (val > 0.6)
    red = changed & ((hue <= 18) | (hue >= 345)) & (sat > 0.55) & (val > 0.5)
    white = changed & (sat < 0.18) & (val > 0.82)
    ys, xs = np.mgrid[0:h, 0:w]
    dx, dy = xs - (w - 1) / 2.0, ys - (h - 1) / 2.0
    return {"changed": changed, "gold": gold, "red": red, "white": white, "dx": dx, "dy": dy, "hue": hue, "h": h, "w": w}


def box(mask: np.ndarray):
    ys, xs = np.nonzero(mask)
    if len(xs) == 0:
        return None
    return int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())


def side(b) -> int:
    return 0 if b is None else max(b[2] - b[0], b[3] - b[1]) + 1


def diagonal_share(mask: np.ndarray, dx: np.ndarray, dy: np.ndarray) -> float:
    n = int(mask.sum())
    if n == 0:
        return float("nan")
    ang = np.degrees(np.arctan2(dy[mask], dx[mask])) % 90.0  # 45 = on a diagonal
    return float((np.abs(ang - 45.0) <= DIAG_DEG).sum()) / n


def luminance(rgb: np.ndarray, mask: np.ndarray) -> float:
    if not mask.any():
        return float("nan")
    f = (rgb[mask].astype(np.float64) / 255.0) ** 2.2
    return float((0.2126 * f[:, 0] + 0.7152 * f[:, 1] + 0.0722 * f[:, 2]).mean())


def mean_hue(hue: np.ndarray, mask: np.ndarray) -> float:
    if not mask.any():
        return float("nan")
    r = np.radians(hue[mask])
    return math.degrees(math.atan2(np.sin(r).mean(), np.cos(r).mean())) % 360.0


def measure(d: Path, tag: str) -> list[str]:
    out = []
    kb, ks = load(d, tag, "kill")
    k = masks(kb, ks)
    h = k["h"]
    near = (np.abs(k["dx"]) < 0.0725 * h) & (np.abs(k["dy"]) < 0.0725 * h)  # the ring and its ticks; the word starts at 0.075 h
    ring = k["gold"] & near
    word = k["gold"] & (k["dx"] >= 0.0725 * h) & (k["dx"] < 0.30 * h) & (np.abs(k["dy"]) < 0.06 * h)
    rb, wb = box(ring), box(word)
    reach = x_reach(k["w"], h)
    out.append(f"{tag} {k['w']}x{h}")
    out.append(f"  1. kill ring: gold box {side(rb)} px = {100.0 * side(rb) / h:.1f} % of the height (bar >= 8 %), {int(ring.sum())} gold px")
    full = box(k["changed"] & near)
    out.append(f"     with its dark outline: {side(full)} px = {100.0 * side(full) / h:.1f} %")
    out.append(f"  3. kill ring: hue {mean_hue(k['hue'], ring):.0f} deg, {100.0 * diagonal_share(ring, k['dx'], k['dy']):.1f} % of its px within {DIAG_DEG:.0f} deg of a diagonal (bar <= 25 %)")
    if wb is not None:
        cap = wb[3] - wb[1] + 1
        left = wb[0] - (k["w"] - 1) / 2.0
        out.append(f"  4. word: its gold px span {wb[2] - wb[0] + 1}x{cap} px: cap height {100.0 * cap / h:.1f} % of the height (bar >= 4 %), "
                   f"left edge {100.0 * left / h:.1f} % of the height right of the centre (the aim box ends at 5.0 %)")
    else:
        out.append("  4. word: none found")
    head_box = None
    for state, colour in (("hit", "white"), ("headshot", "red")):
        b0, s0 = load(d, tag, state)
        m = masks(b0, s0)
        x = m[colour] & (np.abs(m["dx"]) <= reach) & (np.abs(m["dy"]) <= reach)
        xb = box(x)
        head_box = xb if state == "headshot" else head_box
        out.append(f"  {state} X ({colour}): box {side(xb)} px = {100.0 * side(xb) / h:.1f} % of the height, "
                   f"{100.0 * diagonal_share(x, m['dx'], m['dy']):.0f} % within {DIAG_DEG:.0f} deg of a diagonal, hue {mean_hue(m['hue'], x):.0f} deg, "
                   f"kill/X luminance {luminance(ks, ring) / luminance(s0, x):.1f}x")
    eb, es = load(d, tag, "kill_early")
    e = masks(eb, es)
    ring_alone = e["gold"] & near
    hb, hs = load(d, tag, "kill_headshot")
    m = masks(hb, hs)
    ring_both = m["gold"] & near
    # The X's box is read on the headshot alone, at the same frame after the shot (the same size and strength): in the
    # frame with both, the ring's soft edge over the foe's red outline counts as red and stretches the box.
    xb = head_box
    if xb is not None and ring_both.any():
        ys, xs = np.nonzero(ring_both)
        outside = ((xs < xb[0]) | (xs > xb[2]) | (ys < xb[1]) | (ys > xb[3])).sum()
        out.append(f"  1. killing headshot, 5 frames after the shot: head X box {side(xb)} px (read on the headshot alone at that frame); ring px {int(ring_both.sum())} "
                   f"(the kill alone at that frame: {int(ring_alone.sum())}, so {100.0 * ring_both.sum() / max(1, ring_alone.sum()):.0f} % still show); "
                   f"{100.0 * outside / ring_both.sum():.1f} % of them outside the X's box (bar >= 80 %)")
    else:
        out.append("  1. killing headshot: no red X or no ring found")
    return out


def font(size: int):
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def sheet(d: Path, target: Path, notes: dict) -> None:
    cell_w, cell_h, gap, cap_h = 640, 360, 16, 34
    rows = []  # (label, [images])
    for tag, zoom in (("desktop", 1), ("portrait", 2)):
        frames = [Image.open(d / f"{tag}_{s}.png").convert("RGB") for s, _ in STATES]
        w, h = frames[0].size
        whole = []
        for im in frames:
            k = min(cell_w / w, (cell_h if w > h else 640) / h)
            whole.append(im.resize((round(w * k), round(h * k)), Image.LANCZOS) if k < 1.0 else im)
        rows.append((f"{tag} {w}x{h}: the whole screen" + ("" if w <= h else f" (shown at {cell_w / w:.2f}x)"), whole))
        cw, ch = cell_w // zoom, cell_h // zoom
        crops = [im.crop(((w - cw) // 2, (h - ch) // 2, (w - cw) // 2 + cw, (h - ch) // 2 + ch)).resize((cell_w, cell_h), Image.NEAREST) for im in frames]
        rows.append((f"{tag}: round the crosshair, " + ("pixel for pixel" if zoom == 1 else f"each pixel drawn {zoom}x{zoom}"), crops))
    f_cap, f_note = font(22), font(18)
    note_lines = [line for tag in ("desktop", "portrait") for line in notes[tag]]
    width = gap + 4 * (cell_w + gap)
    height = gap + sum(cap_h + cap_h + max(im.size[1] for im in ims) + gap for _, ims in rows) + 24 * len(note_lines) + gap
    canvas = Image.new("RGB", (width, height), (24, 26, 30))
    draw = ImageDraw.Draw(canvas)
    y = gap
    for label, ims in rows:
        draw.text((gap, y + 4), label, fill=(255, 255, 255), font=f_cap)
        y += cap_h
        row_h = max(im.size[1] for im in ims)
        for i, im in enumerate(ims):
            x = gap + i * (cell_w + gap)
            draw.text((x, y + 6), STATES[i][1], fill=(190, 196, 205), font=f_note)
            canvas.paste(im, (x + (cell_w - im.size[0]) // 2, y + cap_h))
        y += cap_h + row_h + gap
    for line in note_lines:
        draw.text((gap, y), line, fill=(215, 220, 228), font=f_note)
        y += 24
    canvas.save(target)


def main() -> int:
    d = Path(sys.argv[1])
    target = Path(sys.argv[2]) if len(sys.argv) > 2 else d / "killmark_sheet.png"
    notes = {tag: measure(d, tag) for tag in ("desktop", "portrait")}
    for tag in notes:
        print("\n".join(notes[tag]))
    sheet(d, target, notes)
    print("SHEET", target)
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Turns the raw Movie Maker renders into ready-to-post clips, and gates them.

usage: finish_clips.py <plan.json> <raw dir> <out dir>

For every planned clip and orientation (raw/<n>_<orient>.avi + .json from render_clip.gd):
  - cuts the loading frames off (the meta file names the first gameplay frame),
  - burns in the hook (first 1.5 s) and the caption (after it), drawn here with PIL so the gate can measure every
    text pixel against the platforms' safe zone,
  - adds a 1.5 s end card "Free in your browser - toonfront.ai-ag.dk",
  - encodes H.264 + AAC, loudness normalised to -14 LUFS (two-pass loudnorm),
  - runs the quality gate: length 9-25 s, no black or frozen stretch, audio not silent, all text inside the safe
    zone, the hero and the victim on screen and not behind a wall or another unit at the decisive instant, no
    unit near the lens filling more than 15 % of any frame, and the slow motion's sound slowed with the picture
    (the JSON also carries the measured pitch drop: the spectral centroid of the gunfire, slow against normal),
  - writes <id>_<orient>.mp4 + .json; rejected clips go to <out>/rejected/ with the reasons.
Then one contact sheet of all clips, and the batch's variety audit: no two delivered clips share map, moment kind
and camera style, and no hook or caption repeats the batch or the last 30 clips of the history file
(--history, default <out dir>/../clip_history.json); the delivered clips are added to it.
Each clip's look (camera, hook type, caption phrasing, layout, position, colours) comes from the plan's "style",
chosen per clip with a seeded random choice (tools/clips/clip_styles.gd).

usage: finish_clips.py <plan.json> <raw dir> <out dir> [--history <file>]  |  finish_clips.py --selftest
"""
import datetime
import json
import re
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

FPS = 60
HOOK_SECONDS = 1.5
END_CARD = 1.5
LENGTH = (9.0, 25.0)
LUFS = -14.0
URL = "toonfront.ai-ag.dk"
# Where text may go, as shares of the frame: (left, top, right, bottom). Vertical: TikTok / Shorts / Reels put their
# buttons in the right ~15 % and the description in the bottom ~20 %, the tabs in the top ~8 %.
SAFE = {"vertical": (0.05, 0.08, 0.85, 0.80), "landscape": (0.05, 0.06, 0.95, 0.88)}
FONT_HEAVY = ["/usr/share/fonts/julietaula-montserrat-fonts/Montserrat-Black.otf", "/usr/share/fonts/open-sans/OpenSans-ExtraBold.ttf",
              "/usr/share/fonts/liberation-sans-fonts/LiberationSans-Bold.ttf"]
FONT_BOLD = ["/usr/share/fonts/julietaula-montserrat-fonts/Montserrat-ExtraBold.otf", "/usr/share/fonts/open-sans/OpenSans-Bold.ttf",
             "/usr/share/fonts/liberation-sans-fonts/LiberationSans-Bold.ttf"]
GOLD = (255, 209, 64, 255)
INK = (10, 16, 32)
# The game's own colours, never new ones: KillFeed.GOLD / PLAIN / BLUE / RED, and CharacterVisual.TEAM_COLORS x 0.3
TEXT_RGB = {"gold": (255, 209, 64), "white": (237, 237, 230)}
TEAM_LIGHT = {0: (115, 184, 255), 1: (255, 115, 102)}
TEAM_DARK = {0: (12, 32, 73), 1: (70, 15, 12)}
HISTORY_WINDOW = 30
CROWD_SHARE = 0.15 # ReplayCamera.CROWD_SHARE: a unit near the lens may fill at most this share of the frame
HASHTAGS = ["#toonfront", "#indiegame", "#gamedev", "#godotengine", "#browsergame", "#shooter"]
KIND_TAGS = {"multi_kill": "#multikill", "headshot_streak": "#headshot", "long_range": "#longshot", "low_hp_kill": "#clutch",
             "capture_under_fire": "#capturetheflag", "last_stand": "#clutch", "finish": "#comeback"}


def font(paths, size):
    for p in paths:
        if Path(p).exists():
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def wrap(draw, text, fnt, width):
    words, lines, line = text.split(), [], ""
    for w in words:
        test = (line + " " + w).strip()
        if draw.textlength(test, font=fnt) <= width or not line:
            line = test
        else:
            lines.append(line)
            line = w
    if line:
        lines.append(line)
    return lines


def text_block(size, orient, lines_spec, centre_y, layout="box", box_rgb=INK, accent=GOLD):
    """An RGBA overlay of text lines kept inside the safe column. lines_spec: [(text, font, colour)].
    layout: box (one rounded dark box, centred), band (a band across the safe column with an accent edge, text left),
    outline (no box, thick dark outline), tag (a box hugging the text at the left edge, accent underline)."""
    w, h = size
    left, _, right, _ = [v * (w if i % 2 == 0 else h) for i, v in enumerate(SAFE[orient])]
    left, right = left + 2, right - 2 # whole pixels inside the line, never on it
    img = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad_x, pad_y = int(w * 0.04), int(h * 0.016)
    accent_w = max(6, int(w * 0.012))
    rows = []
    for text, fnt, colour in lines_spec:
        for line in wrap(d, text, fnt, right - left - 2 * pad_x - (accent_w if layout == "band" else 0)):
            rows.append((line, fnt, colour, d.textbbox((0, 0), line, font=fnt)))
    line_h = [int(f.size * 1.18) for (_, f, _, _) in rows]
    text_w = max(b[2] - b[0] for (_, _, _, b) in rows)
    bh = sum(line_h) + 2 * pad_y
    top, bottom = SAFE[orient][1] * h + 2, SAFE[orient][3] * h - 2
    y0 = max(top, min(centre_y - bh / 2, bottom - bh)) # a long block grows away from the safe zone's edge
    if layout == "band":
        x0, bw = left, right - left
        d.rectangle([x0, y0, x0 + bw - 1, y0 + bh], fill=box_rgb + (190,))
        d.rectangle([x0, y0, x0 + accent_w - 1, y0 + bh], fill=accent)
        align, cx = "left", x0 + accent_w + pad_x
    elif layout == "tag":
        bw = text_w + 2 * pad_x
        x0 = left
        d.rounded_rectangle([x0, y0, x0 + bw - 1, y0 + bh], radius=int(min(bh, w * 0.12) * 0.2), fill=box_rgb + (210,))
        d.rectangle([x0 + pad_x, y0 + bh - max(4, int(h * 0.005)), x0 + bw - 1 - pad_x, y0 + bh - 1], fill=accent)
        align, cx = "left", x0 + pad_x
    else:
        bw = text_w + 2 * pad_x
        cx = max(left + bw / 2, min(w / 2, right - bw / 2))
        x0 = cx - bw / 2
        if layout == "box":
            d.rounded_rectangle([x0, y0, x0 + bw - 1, y0 + bh], radius=int(min(bh, w * 0.12) * 0.25), fill=box_rgb + (200,))
        align = "centre"
    y = y0 + pad_y
    for (line, fnt, colour, box), lh in zip(rows, line_h):
        tw = box[2] - box[0]
        x = cx - tw / 2 - box[0] if align == "centre" else cx - box[0]
        ty = y + (lh - (box[3] - box[1])) / 2 - box[1]
        if layout == "outline":
            d.text((x, ty), line, font=fnt, fill=colour, stroke_width=max(4, int(fnt.size * 0.14)), stroke_fill=(8, 10, 18, 255))
        else:
            d.text((x, ty), line, font=fnt, fill=colour)
        y += lh
    return img


def style_of(plan):
    """The plan's style, with the defaults of an older plan that has none"""
    st = dict(plan.get("style") or {})
    for k, v in {"camera": "follow", "hook_type": "outcome", "layout": "box", "position": "upper", "hook_colour": "gold",
                 "caption_colour": "white", "box_colour": "ink", "caption_variant": 0}.items():
        st.setdefault(k, v)
    return st


def colour(name, team):
    rgb = TEAM_LIGHT.get(team, TEXT_RGB["white"]) if name == "team" else TEXT_RGB.get(name, TEXT_RGB["white"])
    return rgb + (255,)


def end_card(last_frame, size, orient):
    w, h = size
    base = Image.open(last_frame).convert("RGB").resize(size).filter(ImageFilter.GaussianBlur(radius=w * 0.02))
    base = Image.blend(base, Image.new("RGB", size, INK), 0.62)
    over = text_block(size, orient, [("TOON FRONT", font(FONT_HEAVY, int(min(w, h) * 0.12)), GOLD)], h * (0.36 if orient == "vertical" else 0.38))
    sub = text_block(size, orient, [("Free in your browser", font(FONT_BOLD, int(min(w, h) * 0.055)), (255, 255, 255, 255)),
                                    (URL, font(FONT_BOLD, int(min(w, h) * 0.055)), GOLD)], h * (0.55 if orient == "vertical" else 0.64))
    card = base.convert("RGBA")
    card.alpha_composite(over)
    card.alpha_composite(sub)
    text_alpha = Image.new("RGBA", size, (0, 0, 0, 0))
    text_alpha.alpha_composite(over)
    text_alpha.alpha_composite(sub)
    return card.convert("RGB"), text_alpha


def alpha_box(img):
    return img.getchannel("A").getbbox()


def inside(box, size, orient):
    if box is None:
        return True
    w, h = size
    l, t, r, b = SAFE[orient]
    return box[0] >= l * w - 0.5 and box[1] >= t * h - 0.5 and box[2] <= r * w + 0.5 and box[3] <= b * h + 0.5


def ebur128(path, af=""):
    """Integrated loudness (LUFS) and true peak (dBTP) of a file's audio, after an optional filter chain"""
    chain = (af + "," if af else "") + "ebur128=peak=true"
    out = run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-vn", "-af", chain, "-f", "null", "-"]).stderr
    i = re.findall(r"I:\s+(-?[\d.]+) LUFS", out)
    tp = re.findall(r"Peak:\s+(-?[\d.inf]+) dBFS", out)
    return (float(i[-1]) if i else -99.0), (float(tp[-1]) if tp and tp[-1] != "-inf" else -99.0)


def loudness_chain(path):
    """A gain and a brick-wall limiter that bring the mix to LUFS: gunshots are peaky, so plain gain (or a linear
    loudnorm) would clip or fall short. The gain is iterated until the limited mix measures within 0.3 LU."""
    raw_i, _ = ebur128(path)
    if raw_i <= -70.0:
        return "anull", raw_i
    gain = LUFS - raw_i
    chain = ""
    for _ in range(5):
        chain = f"volume={gain:.2f}dB,alimiter=limit=0.79:attack=2:release=60:level=0"
        got, _ = ebur128(path, chain)
        if abs(got - LUFS) <= 0.3:
            break
        gain += LUFS - got
    return chain, raw_i


def probe_duration(path):
    out = run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", str(path)]).stdout
    return float(out.strip() or 0)


def slow_sound(raw, start, gameplay, slow):
    """What the slow motion sounds like, measured on the raw render: the spectral centroid (Hz) of the loud moments
    (gunfire) inside the slow-motion frames and outside them. Sound at half speed is an octave down, so the ratio
    slow / normal is well under 1. None where a part has no loud moment."""
    out = {"speed": slow.get("speed", 1.0), "audio_speed": slow.get("audio_speed", 1.0), "frames": slow.get("frames", []),
           "centroid_hz_normal": None, "centroid_hz_slow": None, "ratio": None}
    if not out["frames"]:
        return out
    import numpy as np
    pcm = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{start:.4f}", "-t", f"{gameplay:.4f}", "-i", str(raw), "-vn", "-ac", "1", "-ar", "48000",
                          "-f", "f32le", "-"], capture_output=True).stdout
    a = np.frombuffer(pcm, dtype=np.float32)
    lo, hi = (int(f / FPS * 48000) for f in out["frames"])
    freqs = np.fft.rfftfreq(2048, 1 / 48000)

    def centroid(parts):
        got = []
        for x in parts:
            for i in range(0, len(x) - 2048, 1024):
                win = x[i:i + 2048] * np.hanning(2048)
                if np.sqrt((win ** 2).mean()) < 0.01:
                    continue
                spec = np.abs(np.fft.rfft(win))
                got.append(float((spec * freqs).sum() / spec.sum()))
        return round(float(np.median(got))) if len(got) >= 3 else None

    out["centroid_hz_normal"] = centroid([a[:lo], a[hi:]])
    out["centroid_hz_slow"] = centroid([a[lo:hi]])
    if out["centroid_hz_normal"] and out["centroid_hz_slow"]:
        out["ratio"] = round(out["centroid_hz_slow"] / out["centroid_hz_normal"], 2)
    return out


def render_reasons(key, crowd, slow=None):
    """The gate's verdict on what the renderer measured: the decisive instant, the crowding of the lens and the
    sound of the slow motion"""
    reasons = []
    if not key:
        reasons.append("the decisive instant was never reached in the render")
    for who in ["hero", "victim"]:
        if who in key:
            if who == "hero" and key.get("shot") == "victim" and key.get("hero_seen_ago", 99.0) <= 1.0:
                continue  # a cut to the victim (ReplayCamera.victim_cut): the hero was on screen in the second before
            if not key[who].get("on_screen"):
                reasons.append(f"the {who} is off screen at the decisive instant ({key[who].get('px')})")
            elif key[who].get("occluded"):
                reasons.append(f"the {who} is behind a wall at the decisive instant")
            elif key[who].get("unit_between"):
                reasons.append(f"the {who} is hidden behind {key[who]['unit_between']} at the decisive instant")
    if crowd.get("worst_share", 0.0) > CROWD_SHARE:
        reasons.append(f"{crowd.get('worst_unit')} fills {crowd['worst_share'] * 100:.0f} % of the frame near the camera "
                       f"at {crowd.get('worst_frame', 0) / FPS:.2f} s (limit {CROWD_SHARE * 100:.0f} %)")
    if slow and slow.get("frames") and abs(slow.get("audio_speed", 1.0) - slow.get("speed", 1.0)) > 0.01:
        reasons.append(f"slow motion at {slow.get('speed')}x with its sound at {slow.get('audio_speed')}x: the sound must slow down with the picture")
    return reasons


def finish_one(plan, raw_dir, out_dir, n, orient):
    raw = raw_dir / f"{n}_{orient}.avi"
    meta_path = raw_dir / f"{n}_{orient}.json"
    if not raw.exists() or not meta_path.exists():
        return None
    meta = json.loads(meta_path.read_text())
    size = (int(meta["size"][0]), int(meta["size"][1]))
    w, h = size
    clip_id = f"{plan['id']}_{orient}"
    work = out_dir / "work" / clip_id
    work.mkdir(parents=True, exist_ok=True)
    start = meta["start_frame"] / FPS
    gameplay = meta["frames"] / FPS
    reasons = []

    # the overlays: measured, not assumed
    st = style_of(plan)
    team = plan.get("team", -1)
    box_rgb = TEAM_DARK.get(team, INK) if st["box_colour"] == "team" else INK
    accent = colour(st["hook_colour"] if st["hook_colour"] != "white" else "gold", team)
    hook = text_block(size, orient, [(plan["hook"], font(FONT_HEAVY, int(w * (0.085 if orient == "vertical" else 0.05))), colour(st["hook_colour"], team))],
                      h * (0.40 if orient == "vertical" else 0.42), st["layout"], box_rgb, accent)
    # vertical: the caption takes the hook's place, in the sky band over the hero; landscape: the bottom band
    caption_y = (0.345 if st["position"] == "upper" else 0.68) if orient == "vertical" else 0.80
    caption = text_block(size, orient, [(plan["caption"], font(FONT_BOLD, int(w * (0.047 if orient == "vertical" else 0.027))), colour(st["caption_colour"], team))],
                         h * caption_y, st["layout"], box_rgb, accent)
    hook.save(work / "hook.png")
    caption.save(work / "caption.png")
    last = work / "last.png"
    run(["ffmpeg", "-v", "error", "-y", "-ss", f"{start + gameplay - 0.05:.3f}", "-i", str(raw), "-frames:v", "1", str(last)])
    if not last.exists():
        reasons.append("could not read the last gameplay frame")
        return {"id": clip_id, "passed": False, "reasons": reasons}
    card, card_text = end_card(last, size, orient)
    card.save(work / "endcard.png")
    boxes = {"hook": alpha_box(hook), "caption": alpha_box(caption), "end_card": alpha_box(card_text)}
    fr = meta.get("feed_rect", [0, 0, 0, 0])
    boxes["kill_feed"] = None if fr[2] <= 0 else (fr[0], fr[1], fr[0] + fr[2], fr[1] + fr[3])
    for name, box in boxes.items():
        if not inside(box, size, orient):
            reasons.append(f"{name} text outside the safe zone: {[round(v) for v in box]} vs {SAFE[orient]} of {size}")

    # cut, burn in, end card, one stream
    inter = work / "inter.mkv"
    graph = (f"[0:v]setpts=PTS-STARTPTS,fps={FPS},format=rgba[g];"
             f"[g][1:v]overlay=0:0:enable='lt(t,{HOOK_SECONDS})'[g1];"
             f"[g1][2:v]overlay=0:0:enable='gte(t,{HOOK_SECONDS})'[g2];"
             f"[g2]format=yuv420p,setsar=1[gv];"
             f"[3:v]fps={FPS},format=yuv420p,setsar=1[ev];"
             f"[0:a]asetpts=PTS-STARTPTS,aresample=48000,aformat=channel_layouts=stereo,afade=t=out:st={gameplay - 0.4:.3f}:d=0.4[ga];"
             f"[4:a]aformat=sample_rates=48000:channel_layouts=stereo[ea];"
             f"[gv][ga][ev][ea]concat=n=2:v=1:a=1[v][a]")
    r = run(["ffmpeg", "-v", "error", "-y", "-ss", f"{start:.4f}", "-t", f"{gameplay:.4f}", "-i", str(raw),
             "-i", str(work / "hook.png"), "-i", str(work / "caption.png"),
             "-framerate", str(FPS), "-loop", "1", "-t", f"{END_CARD}", "-i", str(work / "endcard.png"),
             "-f", "lavfi", "-t", f"{END_CARD}", "-i", "anullsrc=r=48000:cl=stereo",
             "-filter_complex", graph, "-map", "[v]", "-map", "[a]",
             "-c:v", "libx264", "-preset", "medium", "-crf", "16", "-pix_fmt", "yuv420p", "-c:a", "pcm_s16le", str(inter)])
    if r.returncode != 0:
        return {"id": clip_id, "passed": False, "reasons": ["ffmpeg (cut and burn in) failed: " + r.stderr[-400:]]}

    # loudness: measured, gained and limited to LUFS
    ln, raw_lufs = loudness_chain(inter)
    mp4 = out_dir / f"{clip_id}.mp4"
    r = run(["ffmpeg", "-v", "error", "-y", "-i", str(inter), "-c:v", "libx264", "-preset", "medium", "-crf", "19", "-profile:v", "high",
             "-pix_fmt", "yuv420p", "-r", str(FPS), "-af", ln + ",aresample=48000", "-c:a", "aac", "-b:a", "192k", "-ar", "48000", "-movflags", "+faststart",
             "-metadata", f"title={plan['hook'].capitalize()} | Toon Front", "-metadata", "comment=Replay of a simulated Toon Front match. All units are AI bots.",
             str(mp4)])
    if r.returncode != 0:
        return {"id": clip_id, "passed": False, "reasons": ["ffmpeg (encode) failed: " + r.stderr[-400:]]}

    # the gate
    duration = probe_duration(mp4)
    if not LENGTH[0] <= duration <= LENGTH[1]:
        reasons.append(f"length {duration:.2f} s outside {LENGTH[0]}-{LENGTH[1]} s")
    blk = run(["ffmpeg", "-hide_banner", "-i", str(mp4), "-vf", "blackdetect=d=0.25:pic_th=0.95:pix_th=0.08", "-an", "-f", "null", "-"]).stderr
    black = re.findall(r"black_start:([\d.]+) black_end:([\d.]+)", blk)
    if black:
        reasons.append(f"black stretch {black[:2]}")
    frz = run(["ffmpeg", "-hide_banner", "-t", f"{gameplay:.3f}", "-i", str(mp4), "-vf", "freezedetect=n=-60dB:d=0.8", "-an", "-f", "null", "-"]).stderr
    frozen = re.findall(r"freeze_start: ([\d.]+)", frz)
    if frozen:
        reasons.append(f"frozen stretch from {frozen[:2]} s")
    vol = run(["ffmpeg", "-hide_banner", "-t", f"{gameplay:.3f}", "-i", str(mp4), "-af", "volumedetect", "-vn", "-f", "null", "-"]).stderr
    max_db = float((re.findall(r"max_volume: (-?[\d.]+) dB", vol) or ["-91"])[0])
    mean_db = float((re.findall(r"mean_volume: (-?[\d.]+) dB", vol) or ["-91"])[0])
    if raw_lufs < -50.0 or max_db < -30.0 or mean_db < -55.0:
        reasons.append(f"silent audio (raw {raw_lufs:.1f} LUFS, max {max_db} dB, mean {mean_db} dB)")
    final_lufs, final_peak = ebur128(mp4)
    if abs(final_lufs - LUFS) > 1.0:
        reasons.append(f"loudness {final_lufs} LUFS, want {LUFS} +/- 1")
    key = meta.get("key", {})
    crowd = meta.get("crowd", {})
    slow = slow_sound(raw, start, gameplay, meta.get("slow_audio", {}))
    reasons += render_reasons(key, crowd, slow)

    # a still at the decisive instant, for the contact sheet
    still = work / "key.png"
    run(["ffmpeg", "-v", "error", "-y", "-ss", f"{key.get('frame', 0) / FPS:.3f}", "-i", str(mp4), "-frames:v", "1", str(still)])

    passed = not reasons
    if not passed:
        (out_dir / "rejected").mkdir(exist_ok=True)
        mp4 = mp4.rename(out_dir / "rejected" / mp4.name)
    kind_tag = KIND_TAGS.get(plan["kind"], "")
    info = {
        "id": clip_id,
        "file": str(mp4),
        "orientation": orient,
        "title": f"{plan['hook'].capitalize()} {plan['place'] if plan['kind'] not in ('finish', 'long_range') else ''}".strip() + " | Toon Front bot match",
        "caption": f"{plan['caption']}. Every player in this match is an AI bot; the clip is a replay of a simulated match in Toon Front, "
                   f"free in your browser at {URL}",
        "hook": plan["hook"],
        "burned_caption": plan["caption"],
        "hashtags": HASHTAGS + ([kind_tag] if kind_tag else []),
        "disclosure": "All units are AI bots (simulated match). Nothing in the clip is a human player.",
        "style": {k: st[k] for k in ("camera", "hook_type", "caption_variant", "layout", "position", "hook_colour", "caption_colour", "box_colour")}
                 | {"seed": st.get("seed")},
        "source": {"map": plan["map"], "seed": plan["seed"], "match": plan["match"], "recording": plan["rec"],
                   "match_time": [round(plan["clip_start"], 2), round(plan["clip_end"], 2)], "key_time": round(plan["key_time"], 2)},
        "moment": {"kind": plan["kind"], "kinds": plan["kinds"], "score": round(plan["score"], 1), "hero": plan["hero_name"],
                   "team": ["Marines", "Smugglers"][plan["team"]] if plan["team"] in (0, 1) else "?", "place": plan["place"], "facts": plan["facts"]},
        "video": {"duration_s": round(duration, 2), "size": list(size), "fps": FPS, "loudness_lufs": final_lufs, "true_peak_dbfs": final_peak, "raw_loudness_lufs": raw_lufs,
                  "max_volume_db": max_db, "slow_motion": plan["slow"], "slow_motion_audio": slow,
                  "wide_shots": len(plan["wide"]), "render_wall_s": meta.get("render_wall_s"), "crowd": meta.get("crowd")},
        "gate": {"passed": passed, "reasons": reasons, "text_boxes": {k: (list(map(round, v)) if v else None) for k, v in boxes.items()},
                 "safe_zone": SAFE[orient], "key_moment": key},
    }
    (mp4.parent / f"{clip_id}.json").write_text(json.dumps(info, indent=2))
    info["still"] = str(still)
    return info


def contact_sheet(results, out_path):
    tile_v, tile_l, label_w = (270, 480), (480, 270), 520
    rows = {}
    for r in results:
        if r and r.get("still"):
            rows.setdefault(r["id"].rsplit("_", 1)[0], {})[r["orientation"]] = r
    if not rows:
        return
    row_h = tile_v[1] + 20
    sheet = Image.new("RGB", (tile_v[0] + tile_l[0] + label_w + 40, row_h * len(rows) + 20), (18, 22, 34))
    d = ImageDraw.Draw(sheet)
    f_big, f_small = font(FONT_BOLD, 22), font(FONT_BOLD, 16)
    for i, (cid, pair) in enumerate(sorted(rows.items())):
        y = 10 + i * row_h
        x = 10
        for orient, tile in (("vertical", tile_v), ("landscape", tile_l)):
            r = pair.get(orient)
            if r and Path(r["still"]).exists():
                im = Image.open(r["still"]).convert("RGB")
                im.thumbnail(tile)
                sheet.paste(im, (x, y + (tile_v[1] - im.size[1]) // 2 if orient == "landscape" else y))
                colour = (60, 200, 90) if r["gate"]["passed"] else (230, 70, 60)
                d.rectangle([x, y + (tile_v[1] - im.size[1]) // 2 if orient == "landscape" else y, x + im.size[0] - 1,
                             (y + (tile_v[1] - im.size[1]) // 2 if orient == "landscape" else y) + im.size[1] - 1], outline=colour, width=4)
            x += tile[0] + 10
        any_r = pair.get("vertical") or pair.get("landscape")
        st = any_r.get("style", {})
        lines = [any_r["hook"], any_r["burned_caption"], f"{any_r['moment']['kind']}  score {any_r['moment']['score']}",
                 f"camera {st.get('camera')}  hook {st.get('hook_type')}  {st.get('layout')} {st.get('position')}  {st.get('hook_colour')}/{st.get('box_colour')}",
                 f"seed {any_r['source']['seed']}  t {any_r['source']['match_time'][0]}-{any_r['source']['match_time'][1]} s"]
        for orient in ("vertical", "landscape"):
            r = pair.get(orient)
            if r:
                lines.append(f"{orient}: {'PASS' if r['gate']['passed'] else 'REJECT'} {r['video']['duration_s']} s {r['video']['loudness_lufs']} LUFS")
                lines += [f"  - {reason[:60]}" for reason in r["gate"]["reasons"][:2]]
        ty = y
        for j, line in enumerate(lines):
            d.text((x, ty), line, font=f_big if j == 0 else f_small, fill=GOLD if j == 0 else (230, 230, 230))
            ty += 30 if j == 0 else 22
    sheet.save(out_path)


def selftest():
    """The text layouts and both gates' logic, without a render: every layout and position of a worst-case hook and
    caption lands inside the safe zone at both sizes; the safe-zone gate and the variety audit notice what they must."""
    fails = 0

    def report(ok, label):
        nonlocal fails
        fails += not ok
        print(f"{'PASS' if ok else 'FAIL'}  {label}")

    long_caption = "Bot Brandt holds Lighthouse Hill: 4 kills, outnumbered 3 to 1 (2 headshots) " * 2
    for orient, size in (("vertical", (1080, 1920)), ("landscape", (1920, 1080))):
        w, h = size
        worst = []
        for layout in ("box", "band", "outline", "tag"):
            for pos in ((0.345, 0.68) if orient == "vertical" else (0.80,)):
                for name, img in (("hook", text_block(size, orient, [("3 KILLS, OUTNUMBERED 3 TO 1", font(FONT_HEAVY, int(w * (0.085 if orient == "vertical" else 0.05))), GOLD)], h * 0.4, layout)),
                                  ("caption", text_block(size, orient, [(long_caption, font(FONT_BOLD, int(w * (0.047 if orient == "vertical" else 0.027))), (255, 255, 255, 255))], h * pos, layout, TEAM_DARK[1], GOLD))):
                    box = alpha_box(img)
                    if box is None or not inside(box, size, orient):
                        worst.append(f"{layout}/{pos}/{name} {box}")
        report(not worst, f"{orient}: every layout and position keeps the hook and a four-line caption inside the safe zone {worst}")
    report(not inside((int(0.86 * 1080), 300, 1000, 400), (1080, 1920), "vertical"), "the gate rejects text in the right 15 % of a vertical frame")
    report(not inside((100, int(0.81 * 1920), 500, int(0.85 * 1920)), (1080, 1920), "vertical"), "the gate rejects text in the bottom 20 % of a vertical frame")
    a = {"id": "a", "map": "m", "kind": "multi_kill", "camera": "orbit", "hook": "TRIPLE KILL", "caption": "Bot A: three kills"}
    b = dict(a, id="b", hook="3 KILLS IN 4 S", caption="Bot B: three kills")
    c = dict(b, id="c", camera="drone", caption="Bot C: three kills")
    report(len(variety_audit([a, b], [])) == 1, "the variety audit rejects two clips with the same map, kind and camera")
    report(len(variety_audit([a, c], [{"hook": "triple kill ", "caption": "x"}])) == 1, "it rejects a hook from the last 30 clips (case and spaces ignored)")
    report(variety_audit([a, c], [{"hook": "TRIPLE KILL", "caption": "x"}] + [{"hook": f"h{i}", "caption": f"c{i}"} for i in range(30)]) == [],
           "a hook 31 clips back may come again")
    seen = {"on_screen": True, "occluded": False, "unit_between": ""}
    good_key = {"hero": dict(seen), "victim": dict(seen)}
    report(render_reasons(good_key, {"worst_share": 0.12}) == [], "a clean render passes: both seen, the nearest unit fills 12 % of a frame")
    report(any("fills 22 %" in r for r in render_reasons(good_key, {"worst_share": 0.22, "worst_unit": "Kane", "worst_frame": 3})),
           "a unit filling 22 % of a frame near the lens is rejected")
    report(render_reasons(good_key, {}, {"frames": [120, 240], "speed": 0.5, "audio_speed": 0.5}) == [], "slow motion with its sound at the same half speed passes")
    report(any("sound must slow down" in r for r in render_reasons(good_key, {}, {"frames": [120, 240], "speed": 0.5, "audio_speed": 1.0})),
           "slow motion with the sound left at full speed is rejected")
    report(any("hidden behind Vance" in r for r in render_reasons({"hero": dict(seen, unit_between="Vance"), "victim": dict(seen)}, {})),
           "a hero hidden behind another unit at the decisive instant is rejected")
    cut_key = {"shot": "victim", "hero_seen_ago": 0.4, "hero": dict(seen, on_screen=False), "victim": dict(seen)}
    report(render_reasons(cut_key, {}) == [] and render_reasons(dict(cut_key, hero_seen_ago=1.4), {}) and render_reasons(dict(cut_key, shot="follow"), {}),
           "a cut to the victim passes with the hero off screen when the hero was seen in the second before; not after 1.4 s, not in another shot")
    return 1 if fails else 0


def load_history(path):
    try:
        return json.loads(path.read_text()).get("clips", [])
    except (OSError, ValueError):
        return []


def variety_audit(delivered, history_before):
    """The batch's variety gate on what is delivered: the reasons it fails ([] = it passes)"""
    key = lambda t: t.strip().lower()
    used = set()
    for h in history_before[-HISTORY_WINDOW:]:
        used |= {key(h.get("hook", "")), key(h.get("caption", ""))}
    problems, triples, texts = [], set(), set()
    for d in delivered:
        triple = (d["map"], d["kind"], d["camera"])
        if triple in triples:
            problems.append((d["id"], f"two clips share map, kind and camera {triple}"))
        triples.add(triple)
        for field in ("hook", "caption"):
            if key(d[field]) in used:
                problems.append((d["id"], f"{field} repeats one of the last {HISTORY_WINDOW} clips: {d[field]}"))
            if key(d[field]) in texts:
                problems.append((d["id"], f"{field} repeats within the batch: {d[field]}"))
            texts.add(key(d[field]))
    return problems


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--selftest":
        return selftest()
    plan_path, raw_dir, out_dir = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    history_path = Path(sys.argv[sys.argv.index("--history") + 1]) if "--history" in sys.argv else out_dir.parent / "clip_history.json"
    out_dir.mkdir(parents=True, exist_ok=True)
    plans = json.loads(plan_path.read_text())
    history = load_history(history_path)
    results = []
    for n, plan in enumerate(plans):
        for orient in ("vertical", "landscape"):
            r = finish_one(plan, raw_dir, out_dir, n, orient)
            if r is None:
                continue
            results.append(r)
            print(f"{'PASS  ' if r['gate']['passed'] else 'REJECT'} {r['id']}  {r['video']['duration_s']} s  {r['video']['loudness_lufs']} LUFS"
                  + ("" if r["gate"]["passed"] else "  " + "; ".join(r["gate"]["reasons"])) if "gate" in r else f"REJECT {r['id']} {r['reasons']}")
    # the variety gate over the batch: one entry per delivered moment (its two orientations are one clip)
    delivered = []
    for plan in plans:
        mine = [r for r in results if r["id"].rsplit("_", 1)[0] == plan["id"] and r.get("gate", {}).get("passed")]
        if mine:
            st = style_of(plan)
            delivered.append({"id": plan["id"], "map": plan["map"], "kind": plan["kind"], "camera": st["camera"], "hook": plan["hook"],
                              "caption": plan["caption"], "hook_type": st["hook_type"], "layout": st["layout"], "files": [r["file"] for r in mine]})
    problems = variety_audit(delivered, history)
    for clip_id, reason in problems:
        for r in results:
            if r["id"].rsplit("_", 1)[0] == clip_id and r["gate"]["passed"]:
                r["gate"]["passed"] = False
                r["gate"]["reasons"].append("variety: " + reason)
                (out_dir / "rejected").mkdir(exist_ok=True)
                for ext in (".mp4", ".json"):
                    src = out_dir / f"{r['id']}{ext}"
                    if src.exists():
                        src.rename(out_dir / "rejected" / src.name)
                print(f"REJECT {r['id']}  variety: {reason}")
    bad = {c for c, _ in problems}
    now = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
    history += [dict(d, at=now) for d in delivered if d["id"] not in bad]
    history_path.parent.mkdir(parents=True, exist_ok=True)
    history_path.write_text(json.dumps({"window": HISTORY_WINDOW, "clips": history[-200:]}, indent=1))
    contact_sheet([r for r in results if "gate" in r], out_dir / "contact_sheet.png")
    passed = sum(1 for r in results if r.get("gate", {}).get("passed"))
    mix = lambda field: sorted({d[field] for d in delivered if d["id"] not in bad})
    summary = {"clips": len(results), "passed": passed, "rejected": len(results) - passed,
               "variety": {"passed": not problems, "problems": problems, "cameras": mix("camera"), "hook_types": mix("hook_type"),
                           "layouts": mix("layout"), "history": str(history_path), "history_size": len(history)},
               "reasons": [(r["id"], r.get("gate", {}).get("reasons", r.get("reasons"))) for r in results if not r.get("gate", {}).get("passed")]}
    ratios = sorted(r["video"]["slow_motion_audio"]["ratio"] for r in results if r.get("video", {}).get("slow_motion_audio", {}).get("ratio"))
    summary["slow_motion_sound"] = {"clips_measured": len(ratios), "centroid_ratio_slow_to_normal": ratios,
                                    "median": ratios[len(ratios) // 2] if ratios else None}
    worst = max((r["video"].get("crowd") or {}).get("worst_share", 0.0) for r in results if "video" in r) if results else 0.0
    summary["worst_crowd_share"] = round(worst, 3)
    (out_dir / "summary.json").write_text(json.dumps(summary, indent=2))
    print(f"VARIETY {'PASS' if not problems else 'FAIL'}  cameras {mix('camera')}  hooks {mix('hook_type')}  layouts {mix('layout')}")
    print(f"CLIPS {len(results)} passed={passed} rejected={len(results) - passed} sheet={out_dir / 'contact_sheet.png'}")
    return 0 if passed > 0 else 1


if __name__ == "__main__":
    sys.exit(main())

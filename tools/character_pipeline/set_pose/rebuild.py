#!/usr/bin/env python3
"""Rebuilds a clip through a saved key (headless; core.py says how).
usage: rebuild.py <in.glb> <key.json> <out.glb> [--window 6] [--no-plant]"""
import argparse
import json

from core import Clip, Glb, rebuild, write

ap = argparse.ArgumentParser()
ap.add_argument("src"), ap.add_argument("key"), ap.add_argument("dst")
ap.add_argument("--window", type=int, default=6)
ap.add_argument("--no-plant", action="store_true")
a = ap.parse_args()
key = json.load(open(a.key))
clip = Clip(Glb(a.src), key["clip"], key.get("fps", 30))
changed = rebuild(clip, key, a.window, not a.no_plant)
write(clip, changed, a.src, a.dst)
print(f"SETPOSE {key['clip']} frame {key['frame']}: {len(key['bones'])} bones keyed, frames {sorted(changed)[0]}..{sorted(changed)[-1]} "
      f"({len(changed)} of {len(clip.frames)}) rebuilt, {'a loop' if clip.loop else 'a one-shot'}, wrote {a.dst}")

"""Kit reference for a hero weapon: the length and the grip markers of the gun it replaces, read from the kit GLBs.

Pure stdlib (hero_weapons.py and fit_weapon.py import it). Positions are returned in BLENDER space (x, y, z) =
(glTF x, -glTF z, glTF y): the gun points along +Y there. Read-only: never writes into the game tree.
"""
import json
import struct
from pathlib import Path

GAME = Path(__file__).resolve().parents[2]   # read only; falls back to the private repo's own copy
if not (GAME / "assets" / "weapons").exists():
    GAME = Path(__file__).resolve().parents[2]
WEAPONS = GAME / "assets" / "weapons"
PISTOL_SCALE = 0.28   # scenes/weapons/pug_pistol.tscn scales assets/models/blaster.glb by this


def _gltf(path: Path) -> dict:
    b = path.read_bytes()
    return json.loads(b[20:20 + struct.unpack_from("<I", b, 12)[0]])


def _mesh_z(j: dict) -> tuple[float, float]:
    a = j["accessors"][j["meshes"][0]["primitives"][0]["attributes"]["POSITION"]]
    return a["min"][2], a["max"][2]


def kit_gun(name: str) -> str:
    """Hero weapon name (<faction>_<weapon>) -> the kit gun file stem it replaces."""
    faction, weapon = name.split("_", 1)
    return {"blunderbuss": "arms_blunderbuss", "long_rifle": "arms_long_rifle", "keg_mortar": "arms_keg_mortar",
            "pepperbox": "carbine" if faction == "marine" else "blunderbuss", "pistol": "blaster"}[weapon]


def kit_reference(name: str) -> dict:
    stem = kit_gun(name)
    if stem == "blaster":   # no markers in the file; the scene's own are not a grip convention, so use the arms guns'
        j = _gltf(GAME / "assets" / "models" / "blaster.glb")
        lo, hi = _mesh_z(j)
        ref = kit_reference("marine_blunderbuss")
        return {"stem": stem, "length": (hi - lo) * PISTOL_SCALE, "right": ref["right"], "left": None, "muzzle": None}
    j = _gltf(WEAPONS / f"{stem}.glb")
    lo, hi = _mesh_z(j)
    pos = {n["name"]: tuple(n["translation"]) for n in j["nodes"] if n.get("translation")}
    b = lambda p: (p[0], -p[2], p[1])
    return {"stem": stem, "length": hi - lo, "right": b(pos["RightGrip"]), "left": b(pos["LeftGrip"]),
            "muzzle": b(pos["MuzzlePoint"])}


if __name__ == "__main__":
    import sys
    for n in sys.argv[1:] or ["marine_blunderbuss", "marine_long_rifle", "marine_pepperbox", "smuggler_pepperbox", "marine_keg_mortar", "marine_pistol"]:
        r = kit_reference(n)
        print(n, r["stem"], round(r["length"], 3), [round(v, 3) for v in r["right"]])

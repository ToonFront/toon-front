"""Licence check of the mesh pipeline. Exit 1 on any FAIL. build.sh runs it before every build.

The TRELLIS.2 (v2) path must name no NVIDIA research-only code: not in its wheels, not in its image, not in the
code gen_v2 runs (modal_trellis.py and v2_bake.py). The research-only routes must be fenced: v1 runs only with
--non-commercial and auto never picks it; the hf demo backend runs only with NONCOMMERCIAL=1. README "Provenance".

usage: python3 -I tools/character_pipeline/check_licences.py [--quiet] [--modal F] [--bake F] [--gen-mesh F]
The defaults are the files next to this script; pass older copies to see what it catches. It reads source with
ast and runs nothing from it except the two pure gates pick_model() and backend_allowed(), each compiled alone.
Not scanned: docstrings and comments (prose may name what is banned), the FORBIDDEN_* lists in v2_bake.py, and the
string argument of a find_spec() call (the run-time gate names what it looks for).
"""
from __future__ import annotations

import argparse
import ast
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
BANNED = ("nvdiffrast", "nvdiffrec", "cubvh", "to_glb", "remesh", "postprocess")
results: list[tuple[bool, str, str]] = []


def check(name: str, ok: bool, detail: str) -> None:
    results.append((ok, name, detail))


def is_docstring(parent: ast.AST, node: ast.AST) -> bool:
    body = getattr(parent, "body", None)
    return (isinstance(body, list) and body and body[0] is node and isinstance(node, ast.Expr)
            and isinstance(node.value, ast.Constant) and isinstance(node.value.value, str))


def words(root: ast.AST):
    """(line, word) for every identifier, keyword, import name and string constant under root, minus the
    exemptions in the module docstring."""
    skip: set[int] = set()
    for parent in ast.walk(root):
        for child in ast.iter_child_nodes(parent):
            if is_docstring(parent, child):
                skip.add(id(child))
        if isinstance(parent, ast.Assign) and any(isinstance(t, ast.Name) and t.id.startswith("FORBIDDEN_")
                                                  for t in parent.targets):
            skip.add(id(parent))
        if isinstance(parent, ast.Call) and getattr(parent.func, "attr", getattr(parent.func, "id", "")) == "find_spec":
            skip.update(id(a) for a in parent.args if isinstance(a, ast.Constant))

    def walk(node):
        if id(node) in skip:
            return
        line = getattr(node, "lineno", 0)
        if isinstance(node, ast.Name):
            yield line, node.id
        elif isinstance(node, ast.Attribute):
            yield line, node.attr
        elif isinstance(node, ast.Constant) and isinstance(node.value, str):
            yield line, node.value
        elif isinstance(node, ast.keyword) and node.arg:
            yield line, node.arg
        elif isinstance(node, (ast.Import, ast.ImportFrom)):
            if getattr(node, "module", None):
                yield line, node.module
            for a in node.names:
                yield line, a.name
        elif isinstance(node, (ast.FunctionDef, ast.ClassDef)):
            yield line, node.name
        for child in ast.iter_child_nodes(node):
            yield from walk(child)

    yield from walk(root)


def banned_in(roots, label: str) -> list[str]:
    hits = []
    for root in roots:
        for line, word in words(root):
            for b in BANNED:
                if b in word.lower():
                    hits.append(f"{label}:{line} {word[:70]!r} names {b}")
    return hits


def top_level(tree: ast.Module) -> dict[str, ast.AST]:
    defs = {}
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.ClassDef)):
            defs[node.name] = node
        elif isinstance(node, ast.Assign):
            for t in node.targets:
                if isinstance(t, ast.Name):
                    defs[t.id] = node
    return defs


def reachable(defs: dict[str, ast.AST], start: str) -> list[ast.AST]:
    """start and every module-level def or assignment it names, transitively."""
    seen, todo = [], [start]
    while todo:
        name = todo.pop()
        node = defs.get(name)
        if node is None or node in seen:
            continue
        seen.append(node)
        todo += [n.id for n in ast.walk(node) if isinstance(n, ast.Name) and n.id in defs]
    return seen


def pure(tree: ast.Module, name: str, namespace: dict):
    node = top_level(tree).get(name)
    if not isinstance(node, ast.FunctionDef):
        return None
    code = compile(ast.Module(body=[node], type_ignores=[]), f"<{name}>", "exec")
    exec(code, namespace)
    return namespace[name]


def outcome(fn, *args):
    try:
        return fn(*args)
    except SystemExit as e:
        return f"refused ({str(e)[:40]}...)"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--modal", type=Path, default=HERE / "modal_trellis.py")
    ap.add_argument("--bake", type=Path, default=HERE / "v2_bake.py")
    ap.add_argument("--gen-mesh", type=Path, default=HERE / "gen_mesh.py")
    ap.add_argument("--quiet", action="store_true", help="print FAIL lines only")
    a = ap.parse_args()
    modal = ast.parse(a.modal.read_text(), str(a.modal))
    defs = top_level(modal)

    # 1. the v2 image: its wheels and its definition
    for name in ("V2_WHEELS", "v2_image"):
        node = defs.get(name)
        hits = banned_in([node], a.modal.name) if node else [f"no {name} in {a.modal.name}"]
        check(f"v2 {name}", not hits, "; ".join(hits) or "names no research-only code")
    image = defs.get("v2_image")
    strip = image is not None and any(w.endswith("v2_bake.py --strip") for _, w in words(image))
    check("v2 image strips cumesh and o_voxel", strip,
          "runs v2_bake.py --strip" if strip else "no `v2_bake.py --strip` step: cuBVH and o_voxel.postprocess stay in")

    # 2. the code gen_v2 runs: gen_v2, what it names in modal_trellis.py, and v2_bake.py when it imports it
    if "gen_v2" not in defs:
        check("v2 code path", False, f"no gen_v2 in {a.modal.name}")
    else:
        nodes = reachable(defs, "gen_v2")
        for extra in reachable(defs, "gen_v2_batch"):
            if extra not in nodes:
                nodes.append(extra)
        hits = banned_in(nodes, a.modal.name)
        uses_bake = any(w == "v2_bake" for n in nodes for _, w in words(n))
        if uses_bake:
            hits += banned_in([ast.parse(a.bake.read_text(), str(a.bake))], a.bake.name) if a.bake.exists() \
                else [f"gen_v2 imports v2_bake but {a.bake} does not exist"]
        check("v2 code path", not hits,
              "; ".join(hits) or f"gen_v2 + {len(nodes) - 1} helpers" + (f" + {a.bake.name}" if uses_bake else ""))

    # 3. v1 is fenced: pick_model() refuses it without --non-commercial, auto never picks it, gen_v1 refuses too
    pick = pure(modal, "pick_model", {"DINOV3": "dinov3"})
    if pick is None:
        check("v1 fence", False, f"no pick_model() in {a.modal.name}: nothing stops trellis1 or auto falling back to it")
    else:
        got = {case: outcome(pick, *case) for case in
               [("auto", False, True), ("auto", False, False), ("trellis1", False, True), ("trellis1", True, True)]}
        ok = (got[("auto", False, True)] == "trellis2" and got[("trellis1", True, True)] == "trellis1"
              and "trellis1" not in (got[("auto", False, False)], got[("trellis1", False, True)]))
        check("v1 fence", ok, "; ".join(f"{c} -> {r}" for c, r in got.items()))
    g1 = defs.get("gen_v1")
    guarded = isinstance(g1, ast.FunctionDef) and "non_commercial" in [x.arg for x in g1.args.args] and any(
        isinstance(n, ast.If) and any(isinstance(m, ast.Raise) for m in ast.walk(n))
        and any(isinstance(m, ast.Name) and m.id == "non_commercial" for m in ast.walk(n.test)) for n in g1.body)
    check("v1 fence in gen_v1", guarded, "raises without non_commercial" if guarded else
          "gen_v1 runs without a non_commercial argument")

    # 4. the hf demo backend is fenced (it runs the Space as published: nvdiffrast, cuBVH, RMBG-2.0)
    gm = ast.parse(a.gen_mesh.read_text(), str(a.gen_mesh))
    allowed = pure(gm, "backend_allowed", {})
    gm_main = top_level(gm).get("main")
    called = gm_main is not None and any(isinstance(n, ast.Call) and getattr(n.func, "id", "") == "backend_allowed"
                                         for n in ast.walk(gm_main))
    if allowed is None or not called:
        check("hf fence", False, f"{a.gen_mesh.name}: no backend_allowed() called from main(): the demo backend is open")
    else:
        got = {"modal": allowed("modal", {}), "hf": allowed("hf", {}), "hf+NONCOMMERCIAL=1": allowed("hf", {"NONCOMMERCIAL": "1"})}
        ok = got["modal"] is None and isinstance(got["hf"], str) and got["hf+NONCOMMERCIAL=1"] is None
        check("hf fence", ok, "; ".join(f"{k} -> {'runs' if v is None else 'refused'}" for k, v in got.items()))

    for ok, name, detail in results:
        if not (a.quiet and ok):
            print(f"{'PASS' if ok else 'FAIL'} {name}: {detail}")
    return 0 if all(ok for ok, _, _ in results) else 1


if __name__ == "__main__":
    sys.exit(main())

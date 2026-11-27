"""Prepared image -> textured GLB on a Modal GPU. An ephemeral `modal run`, never deployed, scheduled or served.

    modal run tools/character_pipeline/modal_trellis.py --image build/marine/marine_apose_prep.png --out build/marine/raw.glb
    modal run tools/character_pipeline/modal_trellis.py --image <prep.png> --out <file.glb> --model trellis2 --seed 0
    modal run tools/character_pipeline/modal_trellis.py --fetch-only --model trellis1   # cache weights only (CPU, no GPU)
    modal run tools/character_pipeline/modal_trellis.py --smoke-v2                      # TRELLIS.2 kernels, random cond

The input is the demo's own prompt format: the figure already matted, RGB premultiplied on black, square crop
(gen_mesh.py's <stem>_prep.png). No background removal runs here (preprocess_image=False; no rembg / RMBG-2.0).

--model auto      TRELLIS.2 when the DINOv3 weights are in the Volume (see below), else TRELLIS v1.
--model trellis1  microsoft/TRELLIS-image-large (MIT, DINOv2 - not gated). GPU L4: 24 GB covers v1's ~16 GB
                  peak and it is Modal's cheapest 24 GB card.
--model trellis2  microsoft/TRELLIS.2-4B (MIT). GPU RTX-PRO-6000: the prebuilt cu130 wheels the demo Space uses
                  (cumesh, flex_gemm, o_voxel, nvdiffrast, nvdiffrec) carry sm_120 kernels ONLY (measured
                  2026-11-15 by listing the arch strings in each .so), so they cannot run on an L4/L40S/A100.
                  Modal's driver is 610.57 / CUDA 13.3 (nvidia-smi probe, 2026-11-15): cu130 is supported.

Weights live in the Volume `toon-front-trellis-weights` and are fetched once, on CPU, on the first run:
    /TRELLIS-image-large/   microsoft/TRELLIS-image-large @ 25e0d31f   (v1, and v2's sparse-structure decoder)
    /TRELLIS.2-4B/          microsoft/TRELLIS.2-4B @ af44b45f
    /torch/hub/checkpoints  DINOv2 ViT-L/14-reg weights (v1 image encoder, dl.fbaipublicfiles.com)
    /dinov3-vitl16-pretrain-lvd1689m/   NOT fetched by this tool - gated, see below.

Enable TRELLIS.2 (DINOv3 is a gated model; this tool never downloads it and holds no token):
  1. Accept the licence at https://huggingface.co/facebook/dinov3-vitl16-pretrain-lvd1689m with your own account.
  2. With your own Hugging Face login on this machine (`hf auth login`), run these two commands:
       hf download facebook/dinov3-vitl16-pretrain-lvd1689m --local-dir dinov3-vitl16-pretrain-lvd1689m
       modal volume put toon-front-trellis-weights dinov3-vitl16-pretrain-lvd1689m /dinov3-vitl16-pretrain-lvd1689m
  `--model auto` then picks TRELLIS.2. The folder must hold config.json and model.safetensors.

Cost: the entrypoint prints the container seconds (import to return, i.e. model load included) and an estimate
from Modal's list prices (modal.com/pricing, read 2026-11-15). The authoritative number is
`modal billing report --for today -r h --json` filtered on the app name `toon-front-trellis`.

Pinned versions (one block; the image definitions below use exactly these):
    # v1 image - nvidia/cuda:12.1.1-devel-ubuntu22.04 + Python 3.10
    torch==2.4.0 torchvision==0.19.0 xformers==0.0.27.post2          (download.pytorch.org/whl/cu121)
    numpy==1.26.4 pillow==10.4.0 imageio==2.36.1 imageio-ffmpeg==0.5.1 tqdm==4.67.1 easydict==1.13
    opencv-python-headless==4.10.0.84 scipy==1.14.1 trimesh==4.5.3 xatlas==0.0.9 pyvista==0.44.2 vtk==9.3.1
    pymeshfix==0.17.0 igraph==0.11.8 spconv-cu120==2.3.6 cumm-cu120==0.4.9 huggingface_hub==0.26.5
    safetensors==0.4.5 transformers==4.46.3 plyfile==1.1 setuptools==75.6.0 wheel==0.45.1 ninja==1.11.1.3
    utils3d          git EasternJournalist/utils3d @ 9a4eb15e4021b67b12c460c7057d642626897ec8
    nvdiffrast       git NVlabs/nvdiffrast v0.4.0 @ 253ac4fcea7de5f396371124af597e6cc957bfae (built, sm_86+sm_89)
    diff-gauss-rast  git autonomousvision/mip-splatting @ dda02ab5ecf45d6edb8c540d9bb65c7e451345a9 (built, sm_86+sm_89)
    TRELLIS          git microsoft/TRELLIS @ 193e0502b5cb3eb5997ec457d5340e95d09b158e (+ submodule FlexiCubes @ 815e075a)
    dinov2 hub code  git facebookresearch/dinov2 @ 7764ea0f912e53c92e82eb78a2a1631e92725fc8
    # v2 image - debian:trixie-slim + Python 3.12 (the demo Space's recipe, requirements.txt @ Space ebf60b20).
    # trixie, not bookworm: the o_voxel wheel needs CXXABI_1.3.15 (GCC 14 libstdc++); bookworm stops at GCC 12.
    torch==2.11.0 torchvision==0.26.0 triton==3.6.0                    (download.pytorch.org/whl/cu130)
    pillow==12.0.0 imageio==2.37.2 imageio-ffmpeg==0.6.0 tqdm==4.67.1 easydict==1.13
    opencv-python-headless==4.12.0.88 trimesh==4.10.1 transformers==4.57.3 zstandard==0.25.0 kornia==0.8.2
    timm==1.0.22 huggingface_hub==0.36.0 einops==0.8.1 plyfile==1.1 filelock==3.20.0 safetensors==0.6.2
    utils3d          git EasternJournalist/utils3d @ 9a4eb15e4021b67b12c460c7057d642626897ec8
    wheels by URL + sha256 (see V2_WHEELS): flash_attn 2.8.3, flex_gemm 1.0.0, nvdiffrast 0.4.0,
                     nvdiffrec_render 0.0.0, cumesh 0.0.1, o_voxel 0.0.1 (all +torch2.11.0.cu130, cp312)
    trellis2         git huggingface.co/spaces/microsoft/TRELLIS.2 @ ebf60b20fc5a4607f90a1c11c0aab0ceeda5429d
    # weights
    microsoft/TRELLIS-image-large @ 25e0d31ffbebe4b5a97464dd851910efc3002d96
    microsoft/TRELLIS.2-4B        @ af44b45f2e35a493886929c6d786e563ec68364d

Spawn/remote only from THIS module (tools/verifiers/checks/modal_refs.py). The local side is stdlib + modal.
"""
from __future__ import annotations

import json
import time
from pathlib import Path

import modal

_BOOT = time.time()                     # in a container: the moment the module was imported (billing starts ~here)
APP = modal.App("toon-front-trellis")
VOL = modal.Volume.from_name("toon-front-trellis-weights", create_if_missing=True)
W = "/weights"
DINOV3 = "dinov3-vitl16-pretrain-lvd1689m"
V1_REPO, V1_REV = "microsoft/TRELLIS-image-large", "25e0d31ffbebe4b5a97464dd851910efc3002d96"
V2_REPO, V2_REV = "microsoft/TRELLIS.2-4B", "af44b45f2e35a493886929c6d786e563ec68364d"
GPU = {"trellis1": "L4", "trellis2": "RTX-PRO-6000"}
CPU, MEM_MB = 4.0, 32768
# USD per second, modal.com/pricing read 2026-11-15. CPU is per physical core, memory per GiB.
PRICE = {"L4": 0.000222, "RTX-PRO-6000": 0.000842, "cpu_core": 0.0000131, "mem_gib": 0.00000222}

UTILS3D = "utils3d @ git+https://github.com/EasternJournalist/utils3d.git@9a4eb15e4021b67b12c460c7057d642626897ec8"


def _clone(url: str, sha: str, dst: str, submodules: bool = False) -> str:
    sub = " && git submodule update --init --recursive" if submodules else ""
    return f"git init -q {dst} && cd {dst} && git remote add origin {url} && git fetch -q --depth 1 origin {sha} && git checkout -q FETCH_HEAD{sub}"


v1_image = (
    modal.Image.from_registry("nvidia/cuda:12.1.1-devel-ubuntu22.04", add_python="3.10")
    .apt_install("git", "build-essential", "libgl1", "libglib2.0-0", "libxrender1", "libxext6", "libsm6", "libegl1",
                 "libgomp1")   # build-essential: g++ for the two CUDA extensions
    .pip_install("setuptools==75.6.0", "wheel==0.45.1", "ninja==1.11.1.3", "numpy==1.26.4")
    .pip_install("torch==2.4.0", "torchvision==0.19.0", "xformers==0.0.27.post2",
                 index_url="https://download.pytorch.org/whl/cu121")
    .pip_install("pillow==10.4.0", "imageio==2.36.1", "imageio-ffmpeg==0.5.1", "tqdm==4.67.1", "easydict==1.13",
                 "opencv-python-headless==4.10.0.84", "scipy==1.14.1", "trimesh==4.5.3", "xatlas==0.0.9",
                 "pyvista==0.44.2", "vtk==9.3.1", "pymeshfix==0.17.0", "igraph==0.11.8", "spconv-cu120==2.3.6",
                 "cumm-cu120==0.4.9", "huggingface_hub==0.26.5", "safetensors==0.4.5", "transformers==4.46.3", UTILS3D)
    .env({"TORCH_CUDA_ARCH_LIST": "8.6;8.9", "FORCE_CUDA": "1", "MAX_JOBS": "8",   # add_python is clang-built:
          "CC": "gcc", "CXX": "g++", "LDSHARED": "gcc -pthread -shared"})        # its sysconfig says clang++
    .run_commands(
        _clone("https://github.com/NVlabs/nvdiffrast.git", "253ac4fcea7de5f396371124af597e6cc957bfae", "/src/nvdiffrast")
        + " && python -m pip install --no-build-isolation --no-deps /src/nvdiffrast",
        _clone("https://github.com/autonomousvision/mip-splatting.git", "dda02ab5ecf45d6edb8c540d9bb65c7e451345a9",
               "/src/mip-splatting", submodules=True)
        + " && sed -i '1i #include <cstdint>' submodules/diff-gaussian-rasterization/cuda_rasterizer/rasterizer_impl.h"
        + " && python -m pip install --no-build-isolation --no-deps submodules/diff-gaussian-rasterization",
        _clone("https://github.com/microsoft/TRELLIS.git", "193e0502b5cb3eb5997ec457d5340e95d09b158e", "/src/TRELLIS",
               submodules=True),   # FlexiCubes @ 815e075a, pinned by the TRELLIS commit
        _clone("https://github.com/facebookresearch/dinov2.git", "7764ea0f912e53c92e82eb78a2a1631e92725fc8", "/src/dinov2"),
    )
    .pip_install("plyfile==1.1")
    .env({"PYTHONPATH": "/src/TRELLIS", "TORCH_HOME": f"{W}/torch", "HF_HOME": f"{W}/hf",
          "ATTN_BACKEND": "xformers", "SPARSE_ATTN_BACKEND": "xformers", "SPCONV_ALGO": "native"})
)

V2_WHEELS = [  # (url, sha256) - sha256 measured 2026-11-15 on the downloaded files
    ("https://github.com/adithyaxx/flash-attention/releases/download/v2.8.3/flash_attn-2.8.3+cu13torch2.11cxx11abiTRUE-cp312-cp312-linux_x86_64.whl",
     "eea423825f3e12818b98b2078e2cb5ce6fe6b73d22612316d2a55fad4701938f"),
    ("https://github.com/LDYang694/Storages/releases/download/rtxpro6000/flex_gemm-1.0.0%2Btorch2.11.0.cu130-cp312-cp312-linux_x86_64.whl",
     "853bc60af492c911bd375a858a4cca22443e1832c10f1af2fbc01176da5b09e0"),
    ("https://github.com/LDYang694/Storages/releases/download/rtxpro6000/nvdiffrast-0.4.0%2Btorch2.11.0.cu130-cp312-cp312-linux_x86_64.whl",
     "3cc45eefaa0cc9c83da715bbaf869d67f4a764a202502a5b66bcecb4c5a7ec6d"),
    ("https://github.com/LDYang694/Storages/releases/download/rtxpro6000/nvdiffrec_render-0.0.0%2Btorch2.11.0.cu130-cp312-cp312-linux_x86_64.whl",
     "354db3bf6496e1acd693f983502365566a80076264a1e6e0e4cb48da794c771b"),
    ("https://github.com/LDYang694/Storages/releases/download/rtxpro6000/cumesh-0.0.1%2Btorch2.11.0.cu130-cp312-cp312-linux_x86_64.whl",
     "fa7579b1737fb414694b85a825da4bc70a27488038532ddc4c0db94ed15665b3"),
    ("https://github.com/LDYang694/Storages/releases/download/rtxpro6000/o_voxel-0.0.1%2Btorch2.11.0.cu130-cp312-cp312-linux_x86_64.whl",
     "fbb5ac7e539015400145ca4ef8d38148a870b63ecdd6389642f77285fe0bdbd8"),
]

v2_image = (
    modal.Image.from_registry("debian:trixie-slim", add_python="3.12")
    .apt_install("git", "libgl1", "libglib2.0-0", "libgomp1", "gcc", "libc6-dev")   # gcc: triton compiles its CUDA
    .env({"CC": "gcc"})                                                              # driver shim at first use
    .pip_install("torch==2.11.0", "torchvision==0.26.0", "triton==3.6.0", index_url="https://download.pytorch.org/whl/cu130")
    .pip_install("pillow==12.0.0", "imageio==2.37.2", "imageio-ffmpeg==0.6.0", "tqdm==4.67.1", "easydict==1.13",
                 "opencv-python-headless==4.12.0.88", "trimesh==4.10.1", "transformers==4.57.3", "zstandard==0.25.0",
                 "kornia==0.8.2", "timm==1.0.22", "huggingface_hub==0.36.0", "einops==0.8.1", "plyfile==1.1",
                 "filelock==3.20.0", "safetensors==0.6.2", UTILS3D)
    .run_commands("python -m pip install --no-deps " + " ".join(f"'{u}#sha256={h}'" for u, h in V2_WHEELS))
    .run_commands("git clone -q https://huggingface.co/spaces/microsoft/TRELLIS.2 /src/TRELLIS.2"   # no git-lfs: LFS files stay pointers
                  " && git -C /src/TRELLIS.2 checkout -q ebf60b20fc5a4607f90a1c11c0aab0ceeda5429d")
    .env({"PYTHONPATH": "/src/TRELLIS.2", "HF_HOME": f"{W}/hf", "OPENCV_IO_ENABLE_OPENEXR": "1",
          "PYTORCH_CUDA_ALLOC_CONF": "expandable_segments:True", "ATTN_BACKEND": "flash_attn",
          "FLEX_GEMM_AUTOTUNE_CACHE_PATH": "/src/TRELLIS.2/autotune_cache.json"})
)


def _billed(gpu: str, seconds: float) -> float:
    return seconds * (PRICE[gpu] + CPU * PRICE["cpu_core"] + MEM_MB / 1024 * PRICE["mem_gib"])


# ---------------------------------------------------------------- weights (CPU only, no GPU billed)

@APP.function(image=v1_image, volumes={W: VOL}, timeout=1800, cpu=2.0, memory=8192)
def fetch_v1() -> dict:
    import os
    from huggingface_hub import snapshot_download
    t = time.time()
    snapshot_download(V1_REPO, revision=V1_REV, local_dir=f"{W}/TRELLIS-image-large")
    _patch_hub()
    import torch
    torch.hub.load("facebookresearch/dinov2", "dinov2_vitl14_reg", pretrained=True)   # caches into TORCH_HOME
    open(f"{W}/.ready-trellis1", "w").write(V1_REV)
    VOL.commit()
    return {"seconds": round(time.time() - t, 1), "files": sorted(os.listdir(f"{W}/TRELLIS-image-large/ckpts"))}


@APP.function(image=v2_image, volumes={W: VOL}, timeout=1800, cpu=2.0, memory=8192)
def fetch_v2() -> dict:
    import os
    from huggingface_hub import snapshot_download
    t = time.time()
    snapshot_download(V2_REPO, revision=V2_REV, local_dir=f"{W}/TRELLIS.2-4B")
    if not os.path.exists(f"{W}/TRELLIS-image-large/ckpts/ss_dec_conv3d_16l8_fp16.safetensors"):
        snapshot_download(V1_REPO, revision=V1_REV, local_dir=f"{W}/TRELLIS-image-large",
                          allow_patterns=["ckpts/ss_dec_conv3d_16l8_fp16.*"])
    open(f"{W}/.ready-trellis2", "w").write(V2_REV)
    VOL.commit()
    return {"seconds": round(time.time() - t, 1), "files": sorted(os.listdir(f"{W}/TRELLIS.2-4B/ckpts"))}


def _patch_hub() -> None:
    """torch.hub.load('facebookresearch/dinov2', ...) -> the pinned clone in the image, never GitHub's main."""
    import torch
    orig = torch.hub.load

    def load(repo, model, *a, **k):
        if str(repo).startswith("facebookresearch/dinov2"):
            k.pop("source", None)
            return orig("/src/dinov2", model, *a, source="local", **k)
        return orig(repo, model, *a, **k)
    torch.hub.load = load


def _kaolin_shim() -> None:
    """FlexiCubes imports kaolin for one input-shape assertion (check_tensor); this is that check, without kaolin."""
    import sys, types

    def check_tensor(t, shape=None, dtype=None, device=None, throw=True):
        ok = (shape is None or (t.dim() == len(shape) and all(s is None or s == d for s, d in zip(shape, t.shape))))
        ok = ok and (dtype is None or t.dtype == dtype) and (device is None or t.device == device)
        if not ok and throw:
            raise ValueError(f"tensor {tuple(t.shape)} {t.dtype} does not match {shape} {dtype}")
        return ok
    for name in ("kaolin", "kaolin.utils", "kaolin.utils.testing"):
        sys.modules.setdefault(name, types.ModuleType(name))
    sys.modules["kaolin.utils.testing"].check_tensor = check_tensor


def _gpu_info() -> str:
    import torch
    p = torch.cuda.get_device_properties(0)
    return f"{p.name} sm_{p.major}{p.minor} {p.total_memory / 2**30:.0f} GiB, torch {torch.__version__} cuda {torch.version.cuda}"


def _result(model: str, gpu: str, timings: dict, info: dict, glb: bytes | None, error: str | None = None) -> dict:
    s = time.time() - _BOOT
    return {"ok": error is None, "model": model, "gpu": gpu, "container_seconds": round(s, 1),
            "est_usd": round(_billed(gpu, s), 4), "timings": timings, "info": info,
            "glb_bytes": len(glb) if glb else 0, "glb": glb, "error": error}


# ---------------------------------------------------------------- TRELLIS v1

@APP.function(image=v1_image, gpu=GPU["trellis1"], volumes={W: VOL}, timeout=1200, cpu=CPU, memory=MEM_MB,
              scaledown_window=2)
def gen_v1(png: bytes, seed: int, faces: int, texture: int) -> dict:
    import io, os, sys, traceback, types
    os.environ["HF_HUB_OFFLINE"] = "1"
    timings, info = {}, {}
    try:
        t = time.time()
        sys.modules.setdefault("rembg", types.ModuleType("rembg"))   # imported at module top; unused (input pre-matted)
        from unittest import mock
        sys.modules.setdefault("open3d", mock.MagicMock())          # only the text-to-3D pipeline uses it
        _kaolin_shim()
        _patch_hub()
        import torch
        from PIL import Image
        from trellis.pipelines import TrellisImageTo3DPipeline
        from trellis.utils import postprocessing_utils
        info["gpu"] = _gpu_info()
        timings["import_s"] = round(time.time() - t, 1); t = time.time()
        pipe = TrellisImageTo3DPipeline.from_pretrained(f"{W}/TRELLIS-image-large")
        pipe.cuda()
        timings["load_s"] = round(time.time() - t, 1); t = time.time()
        img = Image.open(io.BytesIO(png)).convert("RGB")
        info["input"] = list(img.size)
        out = pipe.run(img, seed=seed, formats=["gaussian", "mesh"], preprocess_image=False)
        torch.cuda.synchronize()
        timings["sample_s"] = round(time.time() - t, 1); t = time.time()
        gs, mesh = out["gaussian"][0], out["mesh"][0]
        raw = int(mesh.faces.shape[0])
        simplify = min(0.98, max(0.0, 1.0 - faces / raw))
        info.update(raw_faces=raw, raw_verts=int(mesh.vertices.shape[0]), gaussians=int(gs.get_xyz.shape[0]),
                    simplify=round(simplify, 4), peak_vram_gib=round(torch.cuda.max_memory_allocated() / 2**30, 1))
        print("RAW", json.dumps(info), json.dumps(timings), flush=True)
        glb = postprocessing_utils.to_glb(gs, mesh, simplify=simplify, texture_size=texture, verbose=False)
        timings["to_glb_s"] = round(time.time() - t, 1)
        info["faces"], info["verts"] = int(len(glb.faces)), int(len(glb.vertices))
        buf = io.BytesIO()
        glb.export(buf, file_type="glb")
        return _result("trellis1", GPU["trellis1"], timings, info, buf.getvalue())
    except Exception:
        return _result("trellis1", GPU["trellis1"], timings, info, None, traceback.format_exc()[-3000:])


# ---------------------------------------------------------------- TRELLIS.2

class _NoRembg:                          # the gated RMBG-2.0 is never loaded: inputs arrive matted
    def __init__(self, **_): pass
    def to(self, *_): pass
    def cuda(self): pass
    def cpu(self): pass


class _StubCond:
    """--smoke-v2 only: random DINOv3-shaped tokens, so every TRELLIS.2 kernel runs without the gated encoder."""
    def __init__(self, **_):
        self.image_size = 512
    def to(self, *_): pass
    def cuda(self): pass
    def cpu(self): pass
    def __call__(self, image):
        import torch
        n = len(image) if isinstance(image, list) else image.shape[0]
        g = torch.Generator(device="cuda").manual_seed(0)
        x = torch.randn(n, 5 + (self.image_size // 16) ** 2, 1024, device="cuda", generator=g)
        return torch.nn.functional.layer_norm(x, x.shape[-1:])


@APP.function(image=v2_image, gpu=GPU["trellis2"], volumes={W: VOL}, timeout=900, cpu=CPU, memory=MEM_MB,
              scaledown_window=2)
def gen_v2(png: bytes | None, seed: int, faces: int, texture: int, smoke: bool = False) -> dict:
    import io, os, sys, tempfile, traceback
    os.environ["HF_HUB_OFFLINE"] = "1"
    timings, info = {}, {}
    try:
        t = time.time()
        import torch
        from PIL import Image
        import o_voxel
        from trellis2.pipelines import Trellis2ImageTo3DPipeline, rembg
        from trellis2.modules import image_feature_extractor as ife
        info["gpu"] = _gpu_info()
        timings["import_s"] = round(time.time() - t, 1); t = time.time()
        rembg._NoRembg, ife._StubCond = _NoRembg, _StubCond
        cfg = json.load(open(f"{W}/TRELLIS.2-4B/pipeline.json"))
        a = cfg["args"]
        a["models"]["sparse_structure_decoder"] = "v1ckpts/ss_dec_conv3d_16l8_fp16"
        a["rembg_model"] = {"name": "_NoRembg", "args": {}}
        if smoke:
            a["image_cond_model"] = {"name": "_StubCond", "args": {}}
        else:
            if not os.path.exists(f"{W}/{DINOV3}/config.json"):
                raise RuntimeError(f"DINOv3 weights missing at {W}/{DINOV3} - see the docstring to enable TRELLIS.2")
            a["image_cond_model"]["args"]["model_name"] = f"{W}/{DINOV3}"
        d = tempfile.mkdtemp()
        os.symlink(f"{W}/TRELLIS.2-4B/ckpts", f"{d}/ckpts")
        os.symlink(f"{W}/TRELLIS-image-large/ckpts", f"{d}/v1ckpts")
        json.dump(cfg, open(f"{d}/pipeline.json", "w"))
        pipe = Trellis2ImageTo3DPipeline.from_pretrained(d)
        pipe.rembg_model = None
        pipe.low_vram = False
        pipe.cuda()
        timings["load_s"] = round(time.time() - t, 1); t = time.time()
        img = Image.open(io.BytesIO(png)).convert("RGB") if png else Image.new("RGB", (518, 518))
        ptype = "512" if smoke else "1024_cascade"
        info.update(input=list(img.size), pipeline_type=ptype, smoke=smoke)
        meshes, (_, _, res) = pipe.run(img, seed=seed, preprocess_image=False, pipeline_type=ptype, return_latent=True)
        torch.cuda.synchronize()
        timings["sample_s"] = round(time.time() - t, 1); t = time.time()
        mesh = meshes[0]
        mesh.simplify(16777216)          # nvdiffrast limit, as the demo
        info.update(raw_faces=int(mesh.faces.shape[0]), raw_verts=int(mesh.vertices.shape[0]), grid=int(res),
                    peak_vram_gib=round(torch.cuda.max_memory_allocated() / 2**30, 1))
        print("RAW", json.dumps(info), json.dumps(timings), flush=True)
        glb = o_voxel.postprocess.to_glb(
            vertices=mesh.vertices, faces=mesh.faces, attr_volume=mesh.attrs, coords=mesh.coords,
            attr_layout=pipe.pbr_attr_layout, grid_size=res, aabb=[[-0.5, -0.5, -0.5], [0.5, 0.5, 0.5]],
            decimation_target=faces, texture_size=texture, remesh=True, remesh_band=1, remesh_project=0, use_tqdm=False)
        timings["to_glb_s"] = round(time.time() - t, 1)
        info["faces"], info["verts"] = int(len(glb.faces)), int(len(glb.vertices))
        path = f"{d}/out.glb"
        glb.export(path, extension_webp=True)
        return _result("trellis2", GPU["trellis2"], timings, info, open(path, "rb").read())
    except Exception:
        return _result("trellis2", GPU["trellis2"], timings, info, None, traceback.format_exc()[-3000:])


# ---------------------------------------------------------------- local side

def _in_volume(path: str) -> bool:
    parent, _, name = path.rstrip("/").rpartition("/")
    try:
        return any(e.path.rstrip("/").rpartition("/")[2] == name for e in VOL.listdir(parent or "/"))
    except Exception:
        return False


@APP.local_entrypoint()
def main(image: str = "", out: str = "", model: str = "auto", seed: int = 0, faces: int = 250000,
         texture: int = 2048, fetch_only: bool = False, smoke_v2: bool = False):
    if model not in ("auto", "trellis1", "trellis2"):
        raise SystemExit(f"--model must be auto, trellis1 or trellis2, not {model!r}")
    if smoke_v2:
        model = "trellis2"
    elif model == "auto":
        model = "trellis2" if _in_volume(f"/{DINOV3}/config.json") else "trellis1"
        if model == "trellis1":
            print(f"auto: DINOv3 not in the Volume at /{DINOV3} -> TRELLIS v1 (docstring says how to enable TRELLIS.2)")
    elif model == "trellis2" and not _in_volume(f"/{DINOV3}/config.json"):
        raise SystemExit(f"TRELLIS.2 needs the gated DINOv3 weights at /{DINOV3} in Volume toon-front-trellis-weights;"
                         " see this file's docstring for the two commands")
    if not _in_volume(f"/.ready-{model}"):
        print(f"first run: caching {model} weights into the Volume on CPU ...")
        print("fetched", json.dumps((fetch_v1 if model == "trellis1" else fetch_v2).remote()))
    if fetch_only:
        return
    if not smoke_v2 and not (image and out):
        raise SystemExit("--image and --out are required")
    png = Path(image).read_bytes() if image else None
    t = time.time()
    if model == "trellis1":
        r = gen_v1.remote(png, seed, faces, texture)
    else:
        r = gen_v2.remote(png, seed, faces, texture, smoke_v2)
    glb = r.pop("glb")
    print("RESULT", json.dumps(r, indent=1))           # raw summary first: a failure after paid GPU time stays diagnosable
    print(f"model {r['model']} | GPU {r['gpu']} | {r['container_seconds']:.0f} GPU-s | est ${r['est_usd']:.3f} "
          f"(list price, modal.com/pricing 2026-11-15) | wall {time.time() - t:.0f} s")
    if not r["ok"]:
        raise SystemExit(1)
    if out:
        Path(out).parent.mkdir(parents=True, exist_ok=True)
        Path(out).write_bytes(glb)
        print(f"wrote {out} ({len(glb) / 1e6:.1f} MB, {r['info'].get('faces')} faces)")

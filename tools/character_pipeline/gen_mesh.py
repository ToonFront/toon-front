"""Image -> textured GLB with TRELLIS.2, on a Modal GPU (default) or the public Hugging Face demo Space.

usage: gen_mesh.py <image> <out_dir> [resolution=1024] [decimation=300000] [texture=2048] [seed=0] [backend=modal|hf]
Saves <out_dir>/<stem>_prep.png (the background-removed prompt) and <out_dir>/<stem>.glb.
modal: runs modal_trellis.py (costs Modal credits; it prints the estimate). Needs a plain studio background.
hf:    the free demo Space with the cached Hugging Face login; its GPU quota is small and has refused work.
"""
import shutil
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

SPACE = "microsoft/TRELLIS.2"
BORDER_STD_MAX = 8.0   # a border this even is a plain studio background
MATTE_TOLERANCE = 26.0  # colour distance (0-255 RGB) from the border colour that still counts as background


def figure_alpha(image: Path):
    """(rgb, alpha) for a figure on a plain background, or None when the border is not one even colour.

    Background = pixels close to the border colour AND connected to the border, so a grey vest inside the figure stays.
    """
    rgb = np.asarray(Image.open(image).convert("RGB")).astype(np.float32)
    border = np.concatenate([rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]])
    if border.std(axis=0).max() > BORDER_STD_MAX:
        return None
    near = np.linalg.norm(rgb - np.median(border, axis=0), axis=2) < MATTE_TOLERANCE
    labels, _ = ndimage.label(near)
    edge = np.unique(np.concatenate([labels[0], labels[-1], labels[:, 0], labels[:, -1]]))
    figure = ndimage.binary_opening(~np.isin(labels, edge[edge > 0]), iterations=1)
    blobs, n = ndimage.label(figure)
    if n == 0:
        return None
    figure = blobs == 1 + int(np.argmax(ndimage.sum(figure, blobs, range(1, n + 1))))
    return rgb, ndimage.gaussian_filter(figure.astype(np.float32), 0.7)


def local_matte(image: Path, dest: Path) -> bool:
    """Cut the figure out locally, without the demo's remote matting step (a second metered Space).

    Writes the demo's own prompt format: square crop around the figure, colour premultiplied on black.
    Returns False when figure_alpha() cannot tell figure from background; the caller then uses the remote step.
    """
    cut = figure_alpha(image)
    if cut is None:
        return False
    rgb, alpha = cut
    ys, xs = np.nonzero(alpha > 0.8)
    half = max(xs.max() - xs.min(), ys.max() - ys.min()) // 2
    x0, y0 = (xs.min() + xs.max()) // 2 - half, (ys.min() + ys.max()) // 2 - half
    canvas = np.zeros((2 * half, 2 * half, 3), np.float32)
    sx0, sy0, sx1, sy1 = max(x0, 0), max(y0, 0), min(x0 + 2 * half, rgb.shape[1]), min(y0 + 2 * half, rgb.shape[0])
    canvas[sy0 - y0:sy1 - y0, sx0 - x0:sx1 - x0] = rgb[sy0:sy1, sx0:sx1] * alpha[sy0:sy1, sx0:sx1, None]
    Image.fromarray(canvas.clip(0, 255).astype(np.uint8)).save(dest)
    return True


def main() -> int:
    image = Path(sys.argv[1]).resolve()
    out = Path(sys.argv[2]).resolve()
    resolution = sys.argv[3] if len(sys.argv) > 3 else "1024"
    decimation = int(sys.argv[4]) if len(sys.argv) > 4 else 300000
    texture = int(sys.argv[5]) if len(sys.argv) > 5 else 2048
    seed = int(sys.argv[6]) if len(sys.argv) > 6 else 0
    backend = sys.argv[7] if len(sys.argv) > 7 else "modal"
    out.mkdir(parents=True, exist_ok=True)
    prep_path = str(out / f"{image.stem}_prep.png")
    dest = out / f"{image.stem}.glb"

    t0 = time.time()
    if backend == "modal":
        if not local_matte(image, Path(prep_path)):
            print("gen_mesh.py: the modal backend needs a figure on one plain background colour", file=sys.stderr)
            return 1
        return subprocess.run(["modal", "run", str(Path(__file__).with_name("modal_trellis.py")), "--image", prep_path,
                               "--out", str(dest), "--faces", str(decimation), "--texture", str(texture),
                               "--seed", str(seed)]).returncode
    from gradio_client import Client, handle_file
    from huggingface_hub import get_token
    # The cached Hugging Face login (HF_TOKEN or `huggingface-cli login`) gives the account's GPU quota;
    # without one the call runs on the anonymous quota of about two minutes a day for the IP address.
    token = get_token()
    print(f"hugging face login: {'yes' if token else 'no, anonymous quota'}", flush=True)
    client = Client(SPACE, token=token, verbose=False)
    client.predict(api_name="/start_session")

    if local_matte(image, Path(prep_path)):
        print("preprocess ok  local matte", flush=True)
    else:
        prep = client.predict(handle_file(str(image)), api_name="/preprocess_image")
        shutil.copy(prep["path"] if isinstance(prep, dict) else prep, prep_path)
        print(f"preprocess ok  {time.time() - t0:.0f}s", flush=True)

    client.predict(
        image=handle_file(prep_path),
        seed=seed,
        resolution=resolution,
        api_name="/image_to_3d",
    )
    print(f"image_to_3d ok {time.time() - t0:.0f}s", flush=True)

    glb, _ = client.predict(
        decimation_target=decimation, texture_size=texture, api_name="/extract_glb"
    )
    shutil.copy(glb, dest)
    print(f"extract_glb ok {time.time() - t0:.0f}s -> {dest} ({dest.stat().st_size / 1e6:.1f} MB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

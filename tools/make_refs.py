"""One-time character reference redraws (run on the Mac; uses the Neuron ledger).

  .venv/bin/python tools/make_refs.py candidates [papa mummy chintu bua]   # draws candidates into work/refs/
  .venv/bin/python tools/make_refs.py pick chintu work/refs/chintu_s2.png  # crops a chosen one into assets/characters/refs
"""
from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from pvi import WORK  # noqa: E402
from pvi.cast import REFS  # noqa: E402
from pvi.images import ImageClient, SafetyBlocked  # noqa: E402

SRC = Path(__file__).resolve().parent.parent / "assets" / "characters" / "source"
BG = "standing alone, full body, facing the camera, plain flat cream background, nobody else in the picture"

JOBS = {
    "papa": (f"The man from image 0, exactly the same face, moustache, glasses and clothes, {BG}",
             [SRC / "ref_papa.png"], (11, 23)),
    "mummy": (f"The woman from image 0, exactly the same face, bun, bindi and green saree, arms crossed, calm "
              f"confident half-smile, {BG}", [SRC / "ref_mummy.png"], (11, 23)),
    # Text only: the old crop shows a child, and the filter blocked it as an input (14 Dec). Adult by design.
    "chintu": ("A 20-year-old Indian college student man, adult face, slim build, light stubble, messy dark brown "
               "hair, blue zip hoodie with a white zipper, grey jeans, white sneakers, holding a smartphone, "
               f"friendly confident smile, {BG}", [], (11, 23, 37)),
    # Text only: with the old crop as input the model copied Mummy's face (14 Dec). A clearly different face.
    "bua": ("A plump 55-year-old Indian aunty, big round face, double chin, thick dark eyebrows, a small gold nose "
            "ring, a grey streak in her black hair tied in a low bun, white sunglasses pushed up on her head, "
            "a purple silk saree with a gold border, many colourful glass bangles on both arms, a cheeky gossip "
            f"grin, {BG}", [], (11, 23, 37)),
}


def candidates(keys):
    cli = ImageClient()
    for k in keys:
        prompt, refs, seeds = JOBS[k]
        for s in seeds:
            out = WORK / "refs" / f"{k}_s{s}.png"
            if out.exists():
                continue
            try:
                cli.generate(prompt, out, refs=refs, size=(768, 1024), seed=s)
                print("ok", out, "| ledger spent today:", cli.ledger.spent())
            except SafetyBlocked:
                print("flagged by the safety filter, skipped:", out.name)


def pick(key, path):
    from PIL import Image
    im = Image.open(path).convert("RGB")
    REFS.mkdir(parents=True, exist_ok=True)
    im.save(REFS / f"{key}_full.png")
    w, h = im.size
    # reference crop: head to hips, under 512px (the API limit), keeps the face large
    crop = im.crop((int(w * 0.10), 0, int(w * 0.90), int(h * 0.70)))
    crop.thumbnail((500, 500))
    crop.save(REFS / f"{key}.png")
    print("saved", REFS / f"{key}.png", crop.size)


if __name__ == "__main__":
    if sys.argv[1] == "candidates":
        candidates(sys.argv[2:] or list(JOBS))
    elif sys.argv[1] == "pick":
        pick(sys.argv[2], sys.argv[3])

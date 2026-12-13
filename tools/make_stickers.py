"""Draw the reusable expression stickers once: each character x 6 expressions (uses the Neuron ledger).

  .venv/bin/python tools/make_stickers.py [papa ...]      # skips stickers that already exist

Output: assets/characters/stickers/<char>_<expr>.png  (round avatar, transparent corners, 512x512)
        assets/characters/stickers/raw/<char>_<expr>.png (the original draw)
"""
from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from PIL import Image, ImageDraw  # noqa: E402

from pvi.cast import CAST, EXPRESSIONS, STICKERS, sticker_prompt  # noqa: E402
from pvi.images import ImageClient, SafetyBlocked  # noqa: E402

RAW = STICKERS / "raw"


def round_avatar(src: Path, out: Path, ring: str) -> None:
    im = Image.open(src).convert("RGB")
    w, h = im.size
    side = int(min(w, h) * 0.72)
    # face + shoulders: the face sits in the upper part of a waist-up portrait
    top = max(0, int(h * 0.02))
    im = im.crop(((w - side) // 2, top, (w - side) // 2 + side, top + side)).resize((512, 512), Image.LANCZOS)
    mask = Image.new("L", (512, 512), 0)
    ImageDraw.Draw(mask).ellipse((8, 8, 504, 504), fill=255)
    outim = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    outim.paste(im, (0, 0), mask)
    ImageDraw.Draw(outim).ellipse((6, 6, 506, 506), outline=ring, width=14)
    out.parent.mkdir(parents=True, exist_ok=True)
    outim.save(out)


BLOCKED = STICKERS / "blocked.json"  # flagged by the safety filter: never sent again (no workaround)


def main(keys):
    import json
    blocked = set(json.loads(BLOCKED.read_text())) if BLOCKED.exists() else set()
    cli = ImageClient()
    for k in keys:
        for e in EXPRESSIONS:
            raw = RAW / f"{k}_{e}.png"
            if raw.name in blocked:
                continue
            if not raw.exists():
                prompt, refs = sticker_prompt(k, e)
                try:
                    cli.generate(prompt, raw, refs=refs, size=(640, 768), seed=7)
                except SafetyBlocked:
                    print("flagged, skipped for good:", raw.name)
                    blocked.add(raw.name)
                    BLOCKED.write_text(json.dumps(sorted(blocked), indent=1))
                    continue
                print("ok", raw.name, "| spent today:", cli.ledger.spent())
            round_avatar(raw, CAST[k].sticker(e), CAST[k].color)


if __name__ == "__main__":
    main(sys.argv[1:] or list(CAST))

"""Offline preview: render a script with estimated voice timings (no API calls).

  .venv/bin/python tools/preview.py tests/fixtures/sample_script.json            # contact sheet of stills
  .venv/bin/python tools/preview.py tests/fixtures/sample_script.json --mp4      # also a silent MP4
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from pvi import WORK, director, render, script  # noqa: E402


def est(text: str) -> float:
    return max(0.9, len(text.split()) / 2.7)


def main(path: str, mp4: bool) -> None:
    s = json.loads(Path(path).read_text())
    errs = script.validate(s)
    if errs:
        print("INVALID:", *errs, sep="\n  ")
    durs = [est(ln["text"]) for ln in script.all_lines(s)]
    tl = director.build(s, durs)
    print("fit:", director.fit_report(tl))
    out = render.prepare(tl, WORK / "preview")
    stills = [round(b["start"] + min(b["dur"] - 0.1, max(0.9, b["dur"] * 0.7)), 2) for b in tl["beats"]]
    res = render.render(out, mp4=(out / "v.mp4") if mp4 else None, stills=stills, cover=out / "cover.jpg")
    print("errors:", res["errors"], "| overflow:", res["overflow"])
    from PIL import Image
    ims = [Image.open(out / f"still_{t:05.2f}.png").resize((270, 480)) for t in stills]
    cols = 5
    sheet = Image.new("RGB", (270 * cols, 480 * ((len(ims) + cols - 1) // cols)))
    for i, im in enumerate(ims):
        sheet.paste(im, ((i % cols) * 270, (i // cols) * 480))
    sheet.save(WORK / "preview_sheet.jpg", quality=85)
    print("sheet:", WORK / "preview_sheet.jpg")


if __name__ == "__main__":
    main(sys.argv[1], "--mp4" in sys.argv)

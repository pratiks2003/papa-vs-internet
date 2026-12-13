"""Cloudflare Workers AI image client (@cf/black-forest-labs/flux-2-klein-4b), free tier, with the Neuron ledger.

Rules from the 14 Dec tests:
- one reference crop per character in the scene, referred to as "the man from image 0" etc.; max 4 refs, each <512px
- short prompts (long ones returned HTTP 400)
- safety filter code 3030 ("output has been flagged"): never reword to get around it. We raise SafetyBlocked and the
  caller drops that scene; screens/diagrams carry the moment instead.
"""
from __future__ import annotations

import base64
import io
import json
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path
from typing import Callable, Optional, Sequence

from . import WORK, env
from .ledger import Ledger, estimate

MODEL = "@cf/black-forest-labs/flux-2-klein-4b"
STYLE = ("Pixar-style 3D animated film still, soft cinematic lighting, warm colours, expressive faces, "
         "highly detailed, no text, no watermark")
MAX_PROMPT = 900


class SafetyBlocked(RuntimeError):
    pass


class ImageError(RuntimeError):
    pass


def _ref_png(path: Path, limit: int = 500) -> bytes:
    from PIL import Image
    im = Image.open(path).convert("RGB")
    im.thumbnail((limit, limit))
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


def build_multipart(fields: dict, refs: Sequence[Path]) -> tuple:
    b = uuid.uuid4().hex
    body = b""
    for k, v in fields.items():
        body += f"--{b}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n".encode()
    for i, r in enumerate(refs):
        body += (f"--{b}\r\nContent-Disposition: form-data; name=\"input_image_{i}\"; filename=\"r{i}.png\"\r\n"
                 f"Content-Type: image/png\r\n\r\n").encode() + _ref_png(Path(r)) + b"\r\n"
    body += f"--{b}--\r\n".encode()
    return body, f"multipart/form-data; boundary={b}"


def is_safety_block(payload: str) -> bool:
    p = payload.lower()
    return "3030" in p or "flagged" in p


class ImageClient:
    def __init__(self, ledger: Optional[Ledger] = None, opener: Callable = None, sleep: Callable = time.sleep):
        self.ledger = ledger or Ledger(WORK / "ledger.json")
        self.opener = opener or urllib.request.urlopen
        self.sleep = sleep

    def generate(self, prompt: str, out: Path, refs: Sequence[Path] = (), size=(896, 1600), seed: int = 11,
                 style: bool = True) -> Path:
        if len(refs) > 4:
            raise ValueError("at most 4 reference images")
        text = f"{prompt.strip()} {STYLE}" if style else prompt.strip()
        if len(text) > MAX_PROMPT:
            raise ValueError(f"prompt too long ({len(text)} > {MAX_PROMPT}); keep prompts short")
        cost = estimate(size[0], size[1], len(refs))
        self.ledger.reserve(cost)
        url = f"https://api.cloudflare.com/client/v4/accounts/{env.require('CF_ACCOUNT_ID')}/ai/run/{MODEL}"
        body, ctype = build_multipart({"prompt": text, "width": size[0], "height": size[1], "seed": seed}, refs)
        last = None
        for attempt in range(3):
            req = urllib.request.Request(url, data=body, headers={
                "Authorization": f"Bearer {env.require('CF_API_TOKEN')}", "Content-Type": ctype})
            try:
                with self.opener(req, timeout=180) as r:
                    res = json.loads(r.read())
                img = (res.get("result") or {}).get("image")
                if not img:
                    raise ImageError(f"no image in response: {str(res)[:200]}")
                self.ledger.charge(cost)
                out = Path(out)
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(base64.b64decode(img))
                return out
            except urllib.error.HTTPError as e:
                payload = e.read().decode("utf-8", "replace")[:500]
                if is_safety_block(payload):
                    self.ledger.charge(cost)  # a flagged output still costs
                    raise SafetyBlocked(payload)
                if e.code in (400, 401, 403):
                    raise ImageError(f"HTTP {e.code}: {payload}")
                if "daily free allocation" in payload.lower() or "4006" in payload:
                    raise ImageError("Cloudflare daily allowance used up: " + payload)
                last = ImageError(f"HTTP {e.code}: {payload}")
            except (urllib.error.URLError, TimeoutError) as e:
                last = ImageError(str(e))
            self.sleep(5 * (attempt + 1))
        raise last

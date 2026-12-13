"""Settings from the process environment, with the local .env (gitignored) as a fallback on the Mac."""
from __future__ import annotations

import os
from typing import Dict, List, Optional

from . import ROOT

_cache: Optional[Dict[str, str]] = None


def _dotenv() -> Dict[str, str]:
    global _cache
    if _cache is None:
        _cache = {}
        p = ROOT / ".env"
        if p.exists():
            for line in p.read_text(encoding="utf-8").splitlines():
                if "=" in line and not line.lstrip().startswith("#"):
                    k, v = line.split("=", 1)
                    _cache[k.strip()] = v.strip().strip('"').strip()
    return _cache


def get(name: str, default: str = "") -> str:
    v = os.environ.get(name)
    if v is None or v == "":
        v = _dotenv().get(name, default)
    return (v or "").strip()


def require(name: str) -> str:
    v = get(name)
    if not v:
        raise RuntimeError(f"missing setting {name}")
    return v


def gemini_keys() -> List[str]:
    keys = [get(f"GEMINI_API_KEY_{i}") for i in range(1, 6)] + [get("GEMINI_API_KEY")]
    return [k for k in keys if k]

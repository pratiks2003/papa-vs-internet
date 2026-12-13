"""Cloudflare Neuron ledger: estimate every image call and stop before the free daily allowance runs out.

Free allowance: 10,000 Neurons/day, reset 00:00 UTC. We stop at CAP (default 9,000) to keep a margin, because
our numbers are estimates. The ledger lives in a JSON file (work/ledger.json); in GitHub Actions the pipeline
loads today's spend from Salesforce first (Usage_Ledger__c) and writes it back after.
"""
from __future__ import annotations

import datetime as dt
import json
from pathlib import Path
from typing import Callable, Optional

DAILY_FREE = 10_000
CAP = 9_000
# Measured 14 Dec 2026 on flux-2-klein-4b: ~140 Neurons for one 896x1600 portrait. Scale by pixels; each
# reference image adds encode cost (estimate 15).
BASE_PIXELS = 896 * 1600
BASE_NEURONS = 140
PER_REF = 15


class BudgetExceeded(RuntimeError):
    pass


def estimate(width: int, height: int, refs: int = 0) -> int:
    return int(round(BASE_NEURONS * (width * height) / BASE_PIXELS + PER_REF * refs))


def utc_day(now: Optional[dt.datetime] = None) -> str:
    return (now or dt.datetime.now(dt.timezone.utc)).strftime("%Y-%m-%d")


class Ledger:
    def __init__(self, path: Path, cap: int = CAP, clock: Callable[[], dt.datetime] = None):
        self.path, self.cap = Path(path), cap
        self.clock = clock or (lambda: dt.datetime.now(dt.timezone.utc))
        self.data = json.loads(self.path.read_text()) if self.path.exists() else {}

    @property
    def day(self) -> str:
        return utc_day(self.clock())

    def spent(self) -> int:
        return int(self.data.get(self.day, {}).get("neurons", 0))

    def remaining(self) -> int:
        return max(0, self.cap - self.spent())

    def seed(self, neurons: int) -> None:
        """Take the larger of local and remote spend for today (remote = Salesforce)."""
        d = self.data.setdefault(self.day, {"neurons": 0, "calls": 0})
        d["neurons"] = max(int(d["neurons"]), int(neurons))
        self._save()

    def reserve(self, cost: int) -> None:
        if self.spent() + cost > self.cap:
            raise BudgetExceeded(f"Neuron budget: spent {self.spent()} + {cost} would pass cap {self.cap} today")

    def charge(self, cost: int) -> None:
        d = self.data.setdefault(self.day, {"neurons": 0, "calls": 0})
        d["neurons"] = int(d["neurons"]) + int(cost)
        d["calls"] = int(d.get("calls", 0)) + 1
        self._save()

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        # keep two weeks
        keep = dict(sorted(self.data.items())[-14:])
        self.data = keep
        self.path.write_text(json.dumps(keep, indent=1))

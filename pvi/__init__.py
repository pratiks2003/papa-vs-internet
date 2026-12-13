"""Papa vs Internet: the factory. Salesforce decides; this package only executes."""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
WORK = ROOT / "work"

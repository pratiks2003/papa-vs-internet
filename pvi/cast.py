"""The cast: fixed looks, reference crops and scene prompts.

Voices and traits are master data in Salesforce (Character__c); this file holds only what the image and render
code needs. One reference crop per character, passed only for the characters in a scene.
"""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Sequence, Tuple

from . import ASSETS

REFS = ASSETS / "characters" / "refs"
STICKERS = ASSETS / "characters" / "stickers"

EXPRESSIONS = ("shocked", "smug", "angry", "laughing", "proud", "facepalm")
# 🙂 = "smug": Mummy's calm, savage half-smile.
STICKER_FALLBACK = {
    "proud": ("laughing", "smug"), "smug": ("proud", "laughing"), "angry": ("facepalm", "shocked"),
    "shocked": ("facepalm", "angry"), "laughing": ("proud", "smug"), "facepalm": ("shocked", "angry"),
}


@dataclass(frozen=True)
class Character:
    key: str
    name: str
    noun: str        # how a prompt refers to them: "the man", "the woman", "the young man"
    look: str        # short look description, used with the reference
    color: str       # UI colour for name tags / bubbles

    @property
    def ref(self) -> Path:
        return REFS / f"{self.key}.png"

    def sticker(self, expression: str) -> Path:
        """Sticker path; falls back to the nearest drawn expression (some were blocked by the safety filter)."""
        for e in (expression,) + STICKER_FALLBACK.get(expression, ()) + EXPRESSIONS:
            p = STICKERS / f"{self.key}_{e}.png"
            if p.exists():
                return p
        return self.ref


CAST: Dict[str, Character] = {
    "papa": Character("papa", "Papa", "the man",
                      "chubby bald Indian man, 55, big black moustache, round gold glasses, orange sweater vest "
                      "over a white shirt", "#f39c12"),
    "mummy": Character("mummy", "Mummy", "the woman",
                       "Indian woman, 48, hair in a bun, red bindi, green saree", "#27ae60"),
    "chintu": Character("chintu", "Chintu", "the young man",
                        "Indian college student, about 20, messy dark hair, blue zip hoodie", "#3498db"),
    "bua": Character("bua", "Bua ji", "the older woman",
                     "Indian woman, 55, purple saree, white sunglasses on her head, many bangles", "#8e44ad"),
}

ORDINAL_NOUNS = {"the man", "the woman", "the young man", "the older woman"}


def scene_refs(characters: Sequence[str]) -> Tuple[List[Path], Dict[str, str]]:
    """Refs for only the characters in the scene, and how the prompt must name each ("the man from image 0")."""
    chars = [CAST[c] for c in characters]
    if len(chars) > 4:
        raise ValueError("at most 4 characters per scene")
    names = {c.key: f"{c.noun} from image {i}" for i, c in enumerate(chars)}
    return [c.ref for c in chars], names


def scene_prompt(action: str, characters: Sequence[str]) -> Tuple[str, List[Path]]:
    """action uses {papa}, {mummy}... placeholders, e.g. "{papa} sits on a sofa staring at his phone, shocked".

    Keeps prompts short: the reference image carries the look, so only identity hints are added.
    """
    refs, names = scene_refs(characters)
    text = action.format(**names)
    ident = "; ".join(f"keep {names[c]} exactly as in the image (same face, clothes, colours)" for c in characters)
    return f"{text}. {ident}. Vertical 9:16 frame, Indian home.", refs


def sticker_prompt(key: str, expression: str) -> Tuple[str, List[Path]]:
    c = CAST[key]
    face = {
        "shocked": "shocked face, wide eyes, mouth open, hands on cheeks",
        "smug": "calm knowing half-smile, one eyebrow raised, arms crossed",
        "angry": "annoyed angry face, frowning, hands on hips",
        "laughing": "laughing out loud, eyes closed with joy",
        "proud": "proud confident smile, thumbs up",
        "facepalm": "facepalm, one hand covering the face, exasperated",
    }[expression]
    p = (f"{c.noun.capitalize()} from image 0, same face and clothes, waist-up portrait, {face}, "
         f"plain flat light grey background")
    return p, [c.ref]

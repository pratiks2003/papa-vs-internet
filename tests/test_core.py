"""Unit tests: no network, no API quota (all HTTP is faked)."""
import base64
import datetime as dt
import io
import json
import tempfile
import unittest
import urllib.error
from pathlib import Path

import numpy as np

from pvi import cast, director, images, ledger, script, seo, voices
from pvi.render import decorate, sticker_for

FIX = Path(__file__).parent / "fixtures"


def load(name="short_script.json"):
    return json.loads((FIX / name).read_text())


class FakeResp(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def http_error(code, body):
    return urllib.error.HTTPError("u", code, "x", {}, io.BytesIO(body.encode()))


class ScriptTests(unittest.TestCase):
    def test_fixtures_valid(self):
        self.assertEqual(script.validate(load()), [])
        self.assertEqual(script.validate(load("sample_script.json")), [])

    def test_rejects_bad(self):
        s = load()
        s["hook"] = "X" * 60
        s["beats"][0]["c"] = "nope"
        s["scenes"][0]["action"] = "no placeholder"
        errs = " | ".join(script.validate(s))
        self.assertIn("hook too long", errs)
        self.assertIn("unknown component", errs)
        self.assertIn("must mention", errs)

    def test_scam_needs_stop_news_tip(self):
        s = load()
        s["beats"] = [b for b in s["beats"] if b["c"] not in ("news", "tip")]
        for b in s["beats"]:
            b.pop("fx", None)
        errs = " | ".join(script.validate(s))
        for need in ("news beat", "tip beat", "STOP"):
            self.assertIn(need, errs)

    def test_never_raises_on_garbage(self):
        for junk in (None, [], "x", {"beats": "x"}, {"beats": [1, 2, 3, 4, 5]}):
            self.assertIsInstance(script.validate(junk), list)

    def test_fx_index_bounds(self):
        s = load()
        s["beats"][1]["fx"] = ["stop@9"]
        self.assertTrue(any("past the last line" in e for e in script.validate(s)))


class DirectorTests(unittest.TestCase):
    def test_timeline_is_contiguous_and_voiced(self):
        s = load()
        n = len(script.all_lines(s))
        tl = director.build(s, [2.0] * n)
        t = 0.0
        for b in tl["beats"]:
            self.assertAlmostEqual(b["start"], t, places=2)
            t = b["start"] + b["dur"]
            for ln in b["lines"]:
                self.assertLess(ln["t1"], b["dur"] + 1e-6)
        self.assertAlmostEqual(tl["END"], t, places=2)
        self.assertEqual(len(tl["VO"]), n)
        self.assertEqual(tl["beats"][0]["start"], 0.0)

    def test_hook_minimum_and_cues(self):
        s = load()
        tl = director.build(s, [0.5] * len(script.all_lines(s)))
        self.assertGreaterEqual(tl["beats"][0]["dur"], director.HOOK_MIN)
        names = [c[0] for c in tl["CUES"]]
        self.assertIn("boom", names)
        self.assertIn("alarm", names)  # stop fx

    def test_chat_messages_follow_lines(self):
        s = load()
        tl = director.build(s, [1.5] * len(script.all_lines(s)))
        chat = next(b for b in tl["beats"] if b["c"] == "chat")
        self.assertEqual(chat["data"]["messages"][0]["t"], chat["lines"][0]["t0"])
        self.assertEqual(chat["data"]["messages"][1]["t"], chat["lines"][1]["t0"])

    def test_fit_report(self):
        s = load()
        tl = director.build(s, [9.0] * len(script.all_lines(s)))
        f = director.fit_report(tl)
        self.assertFalse(f["in_target"])
        self.assertGreater(f["speed_needed"], 1.0)


class LedgerTests(unittest.TestCase):
    def test_reserve_charge_and_reset(self):
        now = [dt.datetime(2026, 12, 14, 23, 0, tzinfo=dt.timezone.utc)]
        with tempfile.TemporaryDirectory() as d:
            lg = ledger.Ledger(Path(d) / "l.json", cap=300, clock=lambda: now[0])
            lg.charge(250)
            with self.assertRaises(ledger.BudgetExceeded):
                lg.reserve(100)
            now[0] = now[0] + dt.timedelta(hours=2)  # past 00:00 UTC
            lg.reserve(100)
            lg.seed(120)
            self.assertEqual(lg.spent(), 120)

    def test_estimate(self):
        self.assertEqual(ledger.estimate(896, 1600), 140)
        self.assertGreater(ledger.estimate(896, 1600, 2), 140)


class ImageTests(unittest.TestCase):
    def setUp(self):
        import os
        os.environ["CF_ACCOUNT_ID"], os.environ["CF_API_TOKEN"] = "acct", "tok"
        self.d = tempfile.TemporaryDirectory()
        self.lg = ledger.Ledger(Path(self.d.name) / "l.json", cap=1000)

    def tearDown(self):
        self.d.cleanup()

    def test_success_charges_ledger(self):
        png = base64.b64encode(b"\x89PNG fake").decode()
        cli = images.ImageClient(self.lg, opener=lambda req, timeout: FakeResp(json.dumps({"result": {"image": png}}).encode()),
                                 sleep=lambda s: None)
        out = cli.generate("a man", Path(self.d.name) / "x.png", size=(512, 512))
        self.assertTrue(out.exists())
        self.assertGreater(self.lg.spent(), 0)

    def test_safety_block_is_not_retried(self):
        calls = []

        def opener(req, timeout):
            calls.append(1)
            raise http_error(400, '{"errors":[{"message":"Your output has been flagged","code":3030}]}')
        cli = images.ImageClient(self.lg, opener=opener, sleep=lambda s: None)
        with self.assertRaises(images.SafetyBlocked):
            cli.generate("x", Path(self.d.name) / "y.png", size=(512, 512))
        self.assertEqual(len(calls), 1)

    def test_budget_stops_before_call(self):
        self.lg.charge(990)
        cli = images.ImageClient(self.lg, opener=lambda *a, **k: self.fail("must not call"), sleep=lambda s: None)
        with self.assertRaises(ledger.BudgetExceeded):
            cli.generate("x", Path(self.d.name) / "z.png")

    def test_prompt_length_guard(self):
        cli = images.ImageClient(self.lg, opener=lambda *a, **k: self.fail("must not call"))
        with self.assertRaises(ValueError):
            cli.generate("x" * 1200, Path(self.d.name) / "z.png")


class CastTests(unittest.TestCase):
    def test_scene_refs_only_for_present_characters(self):
        prompt, refs = cast.scene_prompt("{chintu} hands a phone to {papa}", ["chintu", "papa"])
        self.assertEqual([r.stem for r in refs], ["chintu", "papa"])
        self.assertIn("the young man from image 0", prompt)
        self.assertIn("the man from image 1", prompt)
        self.assertNotIn("image 2", prompt)

    def test_sticker_fallback_exists(self):
        for k in cast.CAST:
            for e in cast.EXPRESSIONS:
                self.assertTrue(cast.CAST[k].sticker(e).exists(), f"{k} {e}")

    def test_sticker_for_speakers(self):
        self.assertEqual(sticker_for("scammer", "sly"), "emoji:😈")
        self.assertIsNone(sticker_for("narrator", "calm"))
        self.assertTrue(sticker_for("papa", "shocked").startswith("stickers/papa_"))

    def test_decorate_lists_needed_files(self):
        s = load()
        tl = director.build(s, [1.0] * len(script.all_lines(s)))
        files = decorate(tl)
        self.assertTrue(all(f.exists() for f in files))


class VoiceTests(unittest.TestCase):
    def test_gemini_rotates_then_succeeds(self):
        pcm = (np.sin(np.arange(24000) / 10) * 10000).astype("<i2").tobytes()
        ok = json.dumps({"candidates": [{"content": {"parts": [{"inlineData": {"data": base64.b64encode(pcm).decode()}}]}}]})
        seen = []

        def opener(req, timeout):
            seen.append((req.full_url.split("/models/")[1].split(":")[0], req.headers.get("X-goog-api-key")))
            if len(seen) < 3:
                raise http_error(429, "quota")
            return FakeResp(ok.encode())
        g = voices.GeminiTTS(["k1", "k2"], opener=opener, sleep=lambda s: None)
        a = g.speak("hi", "Puck")
        self.assertEqual(len(a), 24000)
        self.assertEqual(seen[0], (voices.GEMINI_MODELS[0], "k1"))
        self.assertEqual(seen[1], (voices.GEMINI_MODELS[0], "k2"))
        self.assertEqual(seen[2][0], voices.GEMINI_MODELS[1])

    def test_fallback_to_kokoro_marks_hold(self):
        class DeadGemini:
            def speak(self, *a):
                raise voices.GeminiQuota("all keys exhausted")

        class FakeKokoro:
            def speak(self, text, voice, speed=1.0):
                return np.ones(12000, dtype=np.float32) * .3
        with tempfile.TemporaryDirectory() as d:
            r = voices.synthesize([{"who": "papa", "text": "hello"}, {"who": "mummy", "text": "hi"}], Path(d),
                                  gemini=DeadGemini(), kokoro=FakeKokoro())
        self.assertTrue(r.fallback_used)
        self.assertEqual(r.engines, ["kokoro", "kokoro"])
        self.assertEqual(len(r.notes), 1)  # circuit breaker: one note, not one per line


class SeoTests(unittest.TestCase):
    def test_instagram_caption(self):
        s = load()
        s["seo"]["hashtags"] = ["#a", "b", "#c", "#d", "#e", "#f", "#g"]
        cap = seo.instagram(s)
        self.assertIn(s["news"]["url"], cap)
        self.assertIn("1930", cap)
        self.assertLessEqual(cap.count("#"), 5)
        self.assertLessEqual(len(cap), seo.IG_MAX)

    def test_youtube_limits(self):
        s = load()
        s["seo"]["title"] = "T" * 120
        s["seo"]["keywords"] = ["k" * 90] * 10
        y = seo.youtube(s)
        self.assertLessEqual(len(y["title"]), seo.YT_TITLE_MAX)
        self.assertLessEqual(sum(len(t) + 1 for t in y["tags"]), seo.YT_TAGS_MAX)
        self.assertIn("Source:", y["description"])


class SoundTest(unittest.TestCase):
    def test_no_spark_sounds(self):
        """Owner found the old noise whooshes irritating (like sparks): no effect may be mostly treble static."""
        from pvi import audio
        bank = audio.sfx_bank(np.random.default_rng(3))
        for name, x in bank.items():
            p = np.abs(np.fft.rfft(x)) ** 2
            f = np.fft.rfftfreq(len(x), 1 / audio.SR)
            self.assertLess(p[f > 3000].sum() / p.sum(), 0.01, name)
        for name in ("whoosh", "swoosh", "lock", "tick"):
            self.assertLess(np.abs(bank[name]).max(), 0.5, name)

    def test_music_has_no_hiss(self):
        from pvi import audio
        for seed in range(4):
            m = audio.music(8.0, seed)
            p = np.abs(np.fft.rfft(m)) ** 2
            f = np.fft.rfftfreq(len(m), 1 / audio.SR)
            self.assertLess(p[f > 3000].sum() / p.sum(), 0.005, seed)

    def test_plain_scene_changes_are_silent(self):
        s = {"beats": [{"c": "scene", "lines": [{"who": "papa", "text": "Hello"}]},
                       {"c": "scene", "lines": [{"who": "papa", "text": "Bye"}]}]}
        tl = director.build(s, [1.0, 1.0])
        self.assertNotIn("swoosh", [c[0] for c in tl["CUES"]])


if __name__ == "__main__":
    unittest.main()

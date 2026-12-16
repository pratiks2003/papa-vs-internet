"""News, Salesforce auth, posting guard and publishers. All network calls are faked."""
import io
import json
import os
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

from pvi import news, sfapi, factory
from pvi.publish import instagram, youtube

RSS = b"""<?xml version="1.0"?><rss><channel>
<item><title>Fake RBI officer calls cheat Pune man of Rs 5 lakh - Times of India</title>
<link>https://news.google.com/rss/articles/abc</link><pubDate>Sat, 12 Dec 2026 08:00:00 GMT</pubDate>
<source url="https://timesofindia.indiatimes.com">Times of India</source>
<description>&lt;b&gt;Cyber fraud&lt;/b&gt; via screen sharing app</description></item>
<item><title>Pune man loses Rs 5 lakh to fake RBI officer call</title>
<link>https://www.bing.com/news/apiclick.aspx?url=https%3a%2f%2fexample.in%2fstory&amp;c=1</link>
<pubDate>Sat, 12 Dec 2026 09:00:00 GMT</pubDate><description>scam</description></item>
<item><title>New phone launch prices announced</title><link>https://x.in/p</link>
<pubDate>Fri, 11 Dec 2026 09:00:00 GMT</pubDate></item>
</channel></rss>"""


class Resp(io.BytesIO):
    def __init__(self, body, headers=None):
        super().__init__(body if isinstance(body, bytes) else json.dumps(body).encode())
        self.headers = headers or {}

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


class NewsTests(unittest.TestCase):
    def test_parse_strips_source_suffix_and_html(self):
        items = news.parse_rss(RSS)
        self.assertEqual(len(items), 3)
        self.assertEqual(items[0]["title"], "Fake RBI officer calls cheat Pune man of Rs 5 lakh")
        self.assertEqual(items[0]["source"], "Times of India")
        self.assertEqual(items[0]["date"], "2026-12-12")
        self.assertNotIn("<b>", items[0]["snippet"])

    def test_bad_xml_is_empty(self):
        self.assertEqual(news.parse_rss(b"<not xml"), [])

    def test_bing_publisher_url(self):
        items = news.parse_rss(RSS)
        self.assertEqual(news.publisher_url(items[1]["link"]), "https://example.in/story")
        self.assertEqual(news.publisher_url("https://news.google.com/x"), "https://news.google.com/x")

    def test_cluster_groups_same_story(self):
        groups = news.cluster(news.parse_rss(RSS))
        self.assertEqual(sorted(len(g) for g in groups), [1, 2])

    def test_official(self):
        self.assertTrue(news.is_official({"source": "RBI", "link": "x"}))
        self.assertFalse(news.is_official({"source": "Blog", "link": "https://blog.example.com"}))


class AuthTests(unittest.TestCase):
    def test_parse_auth_url(self):
        a = sfapi.parse_auth_url("force://cid:sec:ref:with:colons@org.my.salesforce.com")
        self.assertEqual(a["refresh_token"], "ref:with:colons")
        self.assertEqual(a["instance"], "https://org.my.salesforce.com")

    def test_bad_auth_url(self):
        with self.assertRaises(sfapi.SalesforceError):
            sfapi.parse_auth_url("https://nope")


class PostGuardTests(unittest.TestCase):
    def test_salesforce_says_no_touches_nothing(self):
        sf = mock.Mock()
        sf.get.return_value = {"episode": None, "reason": "posting disabled"}
        with mock.patch.object(instagram, "publish") as pub:
            factory.post(sf, "Instagram")
        pub.assert_not_called()
        sf.post.assert_not_called()

    def test_only_manual_post_asks_to_skip_the_time_window(self):
        sf = mock.Mock()
        sf.get.return_value = {"episode": None, "reason": "not posting time"}
        factory.post(sf, "YouTube")
        self.assertEqual(sf.get.call_args[0][0], "post/next?platform=YouTube")
        factory.post(sf, "YouTube", now=True)
        self.assertEqual(sf.get.call_args[0][0], "post/next?platform=YouTube&now=1")

    def test_blocked_stops_and_reports(self):
        sf = mock.Mock()
        sf.get.return_value = {"episode": "a01", "video_url": "https://x/r.mp4", "ig_caption": "c"}
        with mock.patch.object(instagram, "publish", side_effect=instagram.InstagramError("API access blocked: x")):
            with self.assertRaises(SystemExit) as cm:
                factory.post(sf, "Instagram")
        self.assertEqual(cm.exception.code, 0)
        body = sf.post.call_args[0][1]
        self.assertTrue(body["blocked"])
        self.assertFalse(body["ok"])


class PublisherTests(unittest.TestCase):
    ENV = {"META_SYSTEM_USER_TOKEN": "t", "IG_USER_ID": "17", "YT_CLIENT_ID": "c", "YT_CLIENT_SECRET": "s",
           "YT_REFRESH_TOKEN": "r"}

    def test_instagram_flow(self):
        replies = iter([{"id": "C1"}, {"status_code": "IN_PROGRESS"}, {"status_code": "FINISHED"},
                        {"id": "M1"}, {"permalink": "https://instagram.com/reel/M1"}])
        calls = []

        def opener(req, timeout=0):
            calls.append(req.full_url)
            return Resp(next(replies))
        with mock.patch.dict(os.environ, self.ENV):
            r = instagram.publish("https://x/r.mp4", "cap", opener=opener, sleep=lambda s: None)
        self.assertEqual(r, {"external_id": "M1", "permalink": "https://instagram.com/reel/M1"})
        self.assertIn("/17/media", calls[0])

    def test_instagram_blocked_raises_once(self):
        n = []

        def opener(req, timeout=0):
            n.append(1)
            raise urllib.error.HTTPError(req.full_url, 400, "x", {}, io.BytesIO(b'{"error":"API access blocked."}'))
        with mock.patch.dict(os.environ, self.ENV):
            with self.assertRaisesRegex(instagram.InstagramError, "API access blocked"):
                instagram.publish("https://x/r.mp4", "cap", opener=opener, sleep=lambda s: None)
        self.assertEqual(len(n), 1)

    def test_instagram_needs_https(self):
        with mock.patch.dict(os.environ, self.ENV):
            with self.assertRaises(instagram.InstagramError):
                instagram.publish("http://x/r.mp4", "cap", opener=None)

    def test_youtube_flow(self):
        replies = iter([Resp(b"MP4"), Resp({"access_token": "A"}), Resp(b"", {"Location": "https://up/1"}),
                        Resp({"id": "V1"})])
        with mock.patch.dict(os.environ, self.ENV):
            r = youtube.publish("https://x/r.mp4", "T" * 150, "d", ["a"], opener=lambda req, timeout=0: next(replies))
        self.assertEqual(r["permalink"], "https://youtube.com/shorts/V1")
        m = youtube.metadata("T" * 150, "d", [])
        self.assertEqual(len(m["snippet"]["title"]), 100)
        self.assertFalse(m["status"]["selfDeclaredMadeForKids"])


if __name__ == "__main__":
    unittest.main()


class VoiceLengthGuardTests(unittest.TestCase):
    def test_overlong_gemini_audio_retries_plain_then_falls_back(self):
        import tempfile
        import numpy as np
        from pvi import voices
        prompts = []

        class FakeGemini:
            def speak(self, prompt, voice):
                prompts.append(prompt)
                return np.full(voices.SR * 20, 0.3, dtype=np.float32)   # 20 s for a 5-word line

        class FakeKokoro:
            def speak(self, text, voice, speed=1.0):
                return np.full(voices.SR * 2, 0.3, dtype=np.float32)
        with tempfile.TemporaryDirectory() as d:
            vr = voices.synthesize([{"who": "papa", "text": "Arre, what is this banner?"}], d,
                                   gemini=FakeGemini(), kokoro=FakeKokoro())
        self.assertEqual(vr.engines, ["kokoro"])
        self.assertEqual(len(prompts), 2)
        self.assertEqual(prompts[1], "Arre, what is this banner?")
        self.assertTrue(vr.fallback_used)

    def test_style_prompt_is_short(self):
        from pvi import voices
        p = voices.style_prompt("papa", "angry", "Who is this?", {})
        self.assertEqual(p, "Who is this?", "no instruction in the spoken text: Gemini reads it aloud")


class PauseTests(unittest.TestCase):
    def test_long_gap_shortened_short_gap_kept(self):
        import numpy as np
        from pvi import voices
        sr = voices.SR
        tone = lambda s: (0.3 * np.sin(np.arange(int(s * sr)) / 3)).astype(np.float32)
        quiet = lambda s: np.zeros(int(s * sr), dtype=np.float32)
        a = np.concatenate([tone(0.5), quiet(1.2), tone(0.5), quiet(0.1), tone(0.5)])
        b = voices.compress_pauses(a)
        self.assertAlmostEqual(len(b) / sr, 1.5 + 0.18 + 0.1, delta=0.06)


class BackupRunTests(unittest.TestCase):
    def test_made_today(self):
        self.assertTrue(factory.made_today({"created_ist": "2026-12-14", "status": "Ready"}, "2026-12-14"))
        self.assertFalse(factory.made_today({"created_ist": "2026-12-13", "status": "Ready"}, "2026-12-14"))
        self.assertFalse(factory.made_today({"created_ist": "2026-12-14", "status": "Failed"}, "2026-12-14"))

    def test_backup_run_skips_news_when_done(self):
        sf = mock.Mock()
        sf.get.return_value = {"created_ist": "2099-01-01", "status": "Ready", "name": "x"}
        with mock.patch.object(factory, "made_today", return_value=True), \
                mock.patch.object(factory, "pump", return_value={"status": "Ready"}), \
                mock.patch.object(factory.news, "fetch") as fetch:
            factory.daily(sf, True, if_needed=True)
        fetch.assert_not_called()


class MoodTests(unittest.TestCase):
    def test_any_mood_word_is_valid_and_voiced(self):
        from pvi import script, voices
        s = json.load(open("tests/fixtures/short_script.json"))
        s["beats"][1]["lines"][0]["emotion"] = "confused"
        self.assertEqual([x for x in script.validate(s) if "emotion" in x], [])
        self.assertEqual(voices.style_prompt("papa", "confused", "Huh?", {}), "Huh?")


class GeminiOnlyForFinalTests(unittest.TestCase):
    LINES = [{"who": "papa", "text": "Arre, what is this?"}, {"who": "chintu", "text": "Papa, never click that."}]

    def fakes(self, fail_after=None):
        import numpy as np
        from pvi import voices
        calls = []

        class G:
            def speak(self, prompt, voice):
                calls.append(prompt)
                if fail_after is not None and sum(1 for c in calls if c != "KOKORO") > fail_after:
                    raise voices.GeminiQuota("429 quota")
                return np.full(voices.SR * 2, 0.3, dtype=np.float32)

        class K:
            def speak(self, text, voice, speed=1.0):
                calls.append("KOKORO")
                return np.full(voices.SR * 1, 0.3, dtype=np.float32)
        return G(), K(), calls

    def test_cached_lines_cost_no_gemini_call(self):
        import tempfile
        from pvi import voices
        with tempfile.TemporaryDirectory() as d:
            g, k, calls = self.fakes()
            voices.synthesize(self.LINES, Path(d) / "a", engine="gemini", gemini=g, kokoro=k, cache_dir=Path(d) / "c")
            gem = lambda: sum(1 for c in calls if c != "KOKORO")
            self.assertEqual(gem(), 2)
            vr = voices.synthesize(self.LINES, Path(d) / "b", engine="gemini", gemini=g, kokoro=k, cache_dir=Path(d) / "c")
            self.assertEqual(gem(), 2, "second render reuses both lines")
            self.assertEqual(vr.engines, ["gemini", "gemini"])

    def test_final_never_uses_kokoro_and_keeps_what_it_bought(self):
        import tempfile
        from pvi import voices
        with tempfile.TemporaryDirectory() as d:
            g, k, calls = self.fakes(fail_after=1)
            with self.assertRaises(voices.GeminiIncomplete) as cm:
                voices.synthesize(self.LINES, Path(d) / "a", engine="gemini", gemini=g, kokoro=k, cache_dir=Path(d) / "c")
            self.assertEqual((cm.exception.done, cm.exception.total), (1, 2))
            self.assertEqual(sum(1 for c in calls if c != "KOKORO"), 2, "line 1 voiced, line 2 hit the quota")
            self.assertEqual(len(list((Path(d) / "c").glob("g_*.wav"))), 1, "the voiced line is cached for the retry")

    def test_preview_uses_no_gemini(self):
        import tempfile
        from pvi import voices
        with tempfile.TemporaryDirectory() as d:
            g, k, calls = self.fakes()
            vr = voices.synthesize(self.LINES, Path(d), engine="kokoro", gemini=g, kokoro=k)
            self.assertEqual(calls, ["KOKORO", "KOKORO"])
            self.assertEqual(vr.engines, ["kokoro", "kokoro"])

    def test_preview_predicts_final_length_before_scenes(self):
        import tempfile
        from pvi import produce as P, voices
        s = json.load(open("tests/fixtures/short_script.json"))
        n = len(__import__("pvi.script", fromlist=["x"]).all_lines(s))
        fake = voices.VoiceResult([Path("x")] * n, [9.0] * n, ["kokoro"] * n, [])   # far too long even at the real Gemini pace
        with tempfile.TemporaryDirectory() as d, mock.patch.object(voices, "synthesize", return_value=fake), \
                mock.patch.object(P, "draw_scenes") as draw:
            r = P.produce(s, Path(d), P.Options(voice_engine="kokoro", draw_scenes=True), log=lambda m: None)
        self.assertEqual(r["stage"], "fit")
        self.assertIn("final voice would run", r["issues"][0])
        draw.assert_not_called()

    def test_final_out_of_quota_reports_voice_stage(self):
        import tempfile
        from pvi import produce as P, voices
        s = json.load(open("tests/fixtures/short_script.json"))
        with tempfile.TemporaryDirectory() as d, \
                mock.patch.object(voices, "synthesize", side_effect=voices.GeminiIncomplete(3, 10, "429")), \
                mock.patch.object(P, "draw_scenes") as draw:
            r = P.produce(s, Path(d), P.Options(final=True), log=lambda m: None)
        self.assertEqual(r["stage"], "voice")
        draw.assert_not_called()


class ReadAloudInstructionTests(unittest.TestCase):
    def test_extra_spoken_words_are_caught_against_the_free_reference(self):
        import tempfile
        import numpy as np
        from pvi import voices

        class G:   # 6 s for a line the reference reads in 2 s: it said something extra
            def speak(self, prompt, voice):
                return np.full(voices.SR * 6, 0.3, dtype=np.float32)

        class K:
            def speak(self, text, voice, speed=1.0):
                return np.full(voices.SR * 2, 0.3, dtype=np.float32)
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(voices.GeminiIncomplete):
                voices.synthesize([{"who": "papa", "text": "Arre, what is this wedding card?"}], Path(d), engine="gemini",
                                  gemini=G(), kokoro=K(), cache_dir=Path(d) / "c")
            self.assertEqual(list((Path(d) / "c").glob("*.wav")), [], "a bad line is never cached")
        self.assertFalse(voices.says_extra(2.6, 2.0))
        self.assertTrue(voices.says_extra(6.0, 2.0))

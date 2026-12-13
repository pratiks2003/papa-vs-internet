"""News fetcher: finds this week's scam and tech news for the Salesforce Scout. Python only fetches and groups;
the Scout and the Fact checker (Salesforce agents) judge.

Sources: Google News RSS and Bing News RSS searches (India, English) + official feeds (RBI press releases). Reading public web text
is allowed (rule 6); nothing is downloaded or reposted. Each cluster of reports about the same story becomes one
signal with its other reports attached, so the Fact checker can count independent sources.
"""
from __future__ import annotations

import datetime as dt
import email.utils
import hashlib
import html
import json
import re
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from typing import Callable, Dict, List, Optional

UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Safari/537.36"
QUERIES = [
    "cyber fraud police warn", "scam alert India", "UPI fraud", "digital arrest scam", "online fraud advisory",
    "cyber crime advisory I4C", "RBI cautions public fraud", "PIB fact check fake", "WhatsApp scam India",
    "OTP fraud", "fake customer care number fraud", "investment fraud WhatsApp group", "APK file scam",
]
OFFICIAL = re.compile(r"(\.gov\.in|\.nic\.in|rbi\.org\.in|npci\.org\.in|cert-in\.org\.in|cybercrime\.gov\.in|pib\.gov\.in|"
                      r"police)", re.I)
OFFICIAL_NAMES = re.compile(r"\b(police|RBI|Reserve Bank|PIB|I4C|NPCI|CERT-In|Ministry|Cyber Cell|DoT|TRAI|SEBI)\b", re.I)
SCAM_WORDS = re.compile(r"(scam|fraud|cheat|duped|lost ₹|lose|fake|phishing|cyber|otp|upi|arrest|apk|hack|beware|warn|"
                        r"advisory|caution|alert)", re.I)
STOP = set("the a an of in on for to and or is are was were be by with from at as after over into this that its it "
           "how why what who rs crore lakh says said".split())


def _get(url: str, opener: Callable, timeout: int = 20) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en-IN,en;q=0.9"})
    with opener(req, timeout=timeout) as r:
        return r.read()


def parse_rss(xml_bytes: bytes, default_source: str = "") -> List[Dict]:
    out = []
    try:
        root = ET.fromstring(xml_bytes.decode("utf-8-sig", "replace").strip())
    except ET.ParseError:
        return out
    for it in root.iter("item"):
        title = html.unescape((it.findtext("title") or "").strip())
        src = it.find("source")
        source = (src.text or "").strip() if src is not None else default_source
        source_url = src.get("url", "") if src is not None else ""
        if source and title.endswith(" - " + source):
            title = title[: -len(" - " + source)].strip()
        title = title.replace("​", "").strip()
        try:
            date = email.utils.parsedate_to_datetime(it.findtext("pubDate") or "").date()
        except (TypeError, ValueError):
            date = dt.date.today()
        desc = re.sub(r"<[^>]+>", " ", html.unescape(it.findtext("description") or ""))
        out.append({"title": title, "link": (it.findtext("link") or "").strip(), "date": date.isoformat(),
                    "source": source, "source_url": source_url, "snippet": re.sub(r"\s+", " ", desc).strip()[:400]})
    return out


def tokens(title: str) -> set:
    words = re.findall(r"[a-z0-9₹]+", title.lower())
    return {w for w in words if w not in STOP and len(w) > 2}


def cluster(items: List[Dict], threshold: float = 0.34) -> List[List[Dict]]:
    groups: List[List[Dict]] = []
    toks: List[set] = []
    for it in items:
        t = tokens(it["title"])
        best, bi = 0.0, -1
        for i, g in enumerate(toks):
            j = len(t & g) / max(1, len(t | g))
            if j > best:
                best, bi = j, i
        if best >= threshold:
            groups[bi].append(it)
            toks[bi] |= t
        else:
            groups.append([it])
            toks.append(set(t))
    return groups


def is_official(it: Dict) -> bool:
    return bool(OFFICIAL.search(it.get("source_url", "") or "") or OFFICIAL.search(it.get("link", ""))
                or (it.get("source", "").lower().startswith(("pib", "rbi", "reserve bank"))))


def publisher_url(link: str) -> str:
    """Bing News RSS links carry the publisher URL in their own 'url=' parameter: read it (no extra request)."""
    q = urllib.parse.urlparse(link)
    if "bing.com" in q.netloc:
        real = urllib.parse.parse_qs(q.query).get("url", [""])[0]
        if real.startswith("http"):
            return real
    return link


def article_text(url: str, opener: Callable, limit: int = 1800) -> str:
    try:
        raw = _get(url, opener, timeout=15).decode("utf-8", "replace")
    except Exception:  # noqa: BLE001
        return ""
    raw = re.sub(r"(?is)<(script|style|noscript|header|footer|nav|aside)[^>]*>.*?</\1>", " ", raw)
    paras = [re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", p))).strip()
             for p in re.findall(r"(?is)<p[^>]*>(.*?)</p>", raw)]
    text = " ".join(p for p in paras if len(p) > 60)
    return text[:limit]


def fetch(opener: Callable = urllib.request.urlopen, days: int = 7, read_top: int = 12,
          today: Optional[dt.date] = None) -> List[Dict]:
    today = today or dt.date.today()
    items: List[Dict] = []
    for q in QUERIES:
        url = ("https://news.google.com/rss/search?" +
               urllib.parse.urlencode({"q": f"{q} when:{days}d", "hl": "en-IN", "gl": "IN", "ceid": "IN:en"}))
        try:
            items += parse_rss(_get(url, opener))
        except Exception:  # noqa: BLE001 - one feed down must not stop the day
            continue
        try:
            burl = "https://www.bing.com/news/search?" + urllib.parse.urlencode({"q": q + " India", "format": "rss", "qft": "interval=\"8\""})
            for it in parse_rss(_get(burl, opener)):
                it["link"] = publisher_url(it["link"])
                items.append(it)
        except Exception:  # noqa: BLE001
            pass
    try:
        for it in parse_rss(_get("https://www.rbi.org.in/pressreleases_rss.xml", opener), "Reserve Bank of India"):
            it["source_url"] = "https://www.rbi.org.in"
            items.append(it)
    except Exception:  # noqa: BLE001
        pass
    seen, uniq = set(), []
    cutoff = (today - dt.timedelta(days=days)).isoformat()
    for it in items:
        key = it["title"].lower()
        if key in seen or it["date"] < cutoff or not SCAM_WORDS.search(it["title"] + " " + it["snippet"]):
            continue
        seen.add(key)
        uniq.append(it)
    groups = cluster(uniq)
    # rank: official first, then more independent outlets, then recency
    def rank(g):
        return (any(is_official(i) or OFFICIAL_NAMES.search(i["title"]) for i in g), len({i["source"] for i in g}),
                max(i["date"] for i in g))
    groups.sort(key=rank, reverse=True)
    signals = []
    for gi, g in enumerate(groups[:40]):
        # prefer an official report, then one with a direct publisher link (citable), then the newest
        g.sort(key=lambda i: (is_official(i), "news.google.com" not in i["link"], i["date"]), reverse=True)
        main = g[0]
        url = main["link"]
        summary = main["snippet"]
        if gi < read_top and "news.google.com" not in url:
            text = article_text(url, opener)
            if text:
                summary = text
        signals.append({
            "key": hashlib.sha1(" ".join(sorted(tokens(main["title"]))).encode()).hexdigest()[:24],
            "title": main["title"][:250], "summary": summary, "source": main["source"], "url": url if url.startswith("https://") else None,
            "date": main["date"], "official": any(is_official(i) or OFFICIAL_NAMES.search(i["title"]) for i in g),
            "kind": "scam", "cluster": " ".join(sorted(tokens(main["title"])))[:250],
            "related": [{"title": i["title"], "source": i["source"], "date": i["date"], "url": i["link"]} for i in g[1:8]],
        })
    return signals

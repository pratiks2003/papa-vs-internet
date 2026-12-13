"""Build platform captions from the Writer's SEO fields. Formatting and platform limits only: the words and
keywords come from the Salesforce Writer agent (judgment stays in Salesforce).

Limits used (keep conservative):
- Instagram caption max 2,200 chars; we keep hashtags to 5 (Instagram caps hashtags per post; 5 is safe).
- YouTube title max 100 chars; description max 5,000; tags total max 500 chars; more than 60 hashtags => all
  ignored, so we use at most 8. "#shorts" helps classification.
"""
from __future__ import annotations

import re
from typing import Any, Dict, List

IG_MAX = 2200
YT_TITLE_MAX = 100
YT_DESC_MAX = 5000
YT_TAGS_MAX = 500
HELP = "Cheated? Call 1930 or report at cybercrime.gov.in"
CTA = "Send this to your Papa 👇"
BASE_TAGS = ["#PapaVsInternet", "#ScamAlert", "#CyberSafety"]


def _tag(t: str) -> str:
    t = re.sub(r"[^\w]", "", str(t).lstrip("#"), flags=re.UNICODE)
    return f"#{t}" if t else ""


def hashtags(seo: Dict[str, Any], limit: int) -> List[str]:
    seen, out = set(), []
    for t in list(seo.get("hashtags") or []) + BASE_TAGS:
        h = _tag(t)
        if h and h.lower() not in seen:
            seen.add(h.lower())
            out.append(h)
    return out[:limit]


def instagram(script: Dict[str, Any]) -> str:
    seo, news = script.get("seo") or {}, script.get("news") or {}
    parts = [seo.get("caption", "").strip()]
    if news.get("url"):
        parts.append(f"📰 Real case: {news.get('source', '')}, {news.get('date', '')}\n🔗 {news['url']}")
    parts += [HELP, CTA]
    kw = [k for k in (seo.get("keywords") or [])][:6]
    if kw:
        parts.append(" · ".join(kw))
    parts.append(" ".join(hashtags(seo, 5)))
    text = "\n\n".join(p for p in parts if p)
    return text[:IG_MAX]


def youtube(script: Dict[str, Any]) -> Dict[str, Any]:
    seo, news = script.get("seo") or {}, script.get("news") or {}
    title = (seo.get("yt_title") or seo.get("title") or script.get("hook", "")).strip()
    if "#shorts" not in title.lower():
        title = f"{title} #shorts" if len(title) + 8 <= YT_TITLE_MAX else title
    title = title[:YT_TITLE_MAX]
    tags_h = hashtags(seo, 8)
    desc = [seo.get("description") or seo.get("caption", "")]
    if news.get("url"):
        desc.append(f"This really happened: {news.get('source', '')} ({news.get('date', '')})\nSource: {news['url']}")
    desc += [HELP, CTA, "New episode daily. Subscribe so Papa stops falling for scams 😅", " ".join(tags_h)]
    tags, total = [], 0
    for k in list(seo.get("keywords") or []) + ["Papa vs Internet", "scam awareness", "cyber safety India"]:
        k = str(k).strip()
        if k and k.lower() not in {t.lower() for t in tags} and total + len(k) + 1 <= YT_TAGS_MAX:
            tags.append(k)
            total += len(k) + 1
    return {"title": title, "description": "\n\n".join(d for d in desc if d)[:YT_DESC_MAX], "tags": tags}

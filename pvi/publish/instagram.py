"""Instagram Reels publishing (Graph API v27.0 with the system-user token; same flow that worked for Unsent).

Runs ONLY from GitHub Actions, and only through pvi.factory.post (guarded by Salesforce). On "API access blocked"
the caller stops everything at once: no retries, no fallbacks.

Flow: POST /{ig}/media (media_type=REELS, video_url) -> poll status_code until FINISHED (about once a minute)
      -> POST /{ig}/media_publish -> GET permalink
"""
from __future__ import annotations

import json
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Callable, Dict

from .. import env

GRAPH = "https://graph.facebook.com/v27.0"


class InstagramError(RuntimeError):
    pass


def _call(method: str, path: str, params: Dict[str, str], opener: Callable) -> dict:
    params = {**params, "access_token": env.require("META_SYSTEM_USER_TOKEN")}
    data = urllib.parse.urlencode(params).encode()
    url = f"{GRAPH}/{path}"
    req = urllib.request.Request(url if method == "POST" else f"{url}?{data.decode()}",
                                 data=data if method == "POST" else None, method=method)
    try:
        with opener(req, timeout=60) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace")[:500]
        if "API access blocked" in body:
            raise InstagramError("API access blocked: " + body)
        raise InstagramError(f"HTTP {e.code} on {path}: {body}")


def publish(video_url: str, caption: str, opener: Callable = urllib.request.urlopen, sleep: Callable = time.sleep,
            max_wait_s: int = 900) -> Dict[str, str]:
    ig = env.require("IG_USER_ID")
    if not video_url.startswith("https://"):
        raise InstagramError("video_url must be public https")
    c = _call("POST", f"{ig}/media", {"media_type": "REELS", "video_url": video_url, "caption": caption[:2200],
                                      "share_to_feed": "true"}, opener)
    cid = c["id"]
    waited = 0
    while True:
        st = _call("GET", cid, {"fields": "status_code,status"}, opener)
        code = st.get("status_code")
        if code == "FINISHED":
            break
        if code in ("ERROR", "EXPIRED") or waited >= max_wait_s:
            raise InstagramError(f"container {cid}: {code} {st.get('status')}")
        sleep(60)
        waited += 60
    pub = _call("POST", f"{ig}/media_publish", {"creation_id": cid}, opener)
    mid = pub["id"]
    link = _call("GET", mid, {"fields": "permalink"}, opener).get("permalink")
    return {"external_id": mid, "permalink": link}

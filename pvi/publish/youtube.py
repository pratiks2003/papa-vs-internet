"""YouTube Shorts upload (YouTube Data API v3, resumable upload; same approach that works for Unsent).

Only through pvi.factory.post (guarded by Salesforce). Uploads are public, not made for kids.
"""
from __future__ import annotations

import json
import urllib.parse
import urllib.request
from typing import Callable, Dict, List

from .. import env

TOKEN_URL = "https://oauth2.googleapis.com/token"
UPLOAD_URL = "https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status"
CATEGORY_EDUCATION = "27"


def access_token(opener: Callable) -> str:
    body = urllib.parse.urlencode({"client_id": env.require("YT_CLIENT_ID"), "client_secret": env.require("YT_CLIENT_SECRET"),
                                   "refresh_token": env.require("YT_REFRESH_TOKEN"), "grant_type": "refresh_token"}).encode()
    with opener(urllib.request.Request(TOKEN_URL, data=body), timeout=30) as r:
        return json.loads(r.read())["access_token"]


def metadata(title: str, description: str, tags: List[str]) -> dict:
    return {"snippet": {"title": title[:100], "description": description[:5000], "tags": tags,
                        "categoryId": CATEGORY_EDUCATION, "defaultLanguage": "en-IN"},
            "status": {"privacyStatus": "public", "selfDeclaredMadeForKids": False}}


def publish(video_url: str, title: str, description: str, tags: List[str],
            opener: Callable = urllib.request.urlopen) -> Dict[str, str]:
    with opener(urllib.request.Request(video_url, headers={"User-Agent": "pvi-factory"}), timeout=120) as r:
        video = r.read()
    tok = access_token(opener)
    meta = json.dumps(metadata(title, description, tags)).encode()
    req = urllib.request.Request(UPLOAD_URL, data=meta, method="POST", headers={
        "Authorization": f"Bearer {tok}", "Content-Type": "application/json; charset=UTF-8",
        "X-Upload-Content-Type": "video/mp4", "X-Upload-Content-Length": str(len(video))})
    with opener(req, timeout=60) as r:
        location = r.headers["Location"]
    up = urllib.request.Request(location, data=video, method="PUT", headers={
        "Authorization": f"Bearer {tok}", "Content-Type": "video/mp4"})
    with opener(up, timeout=600) as r:
        vid = json.loads(r.read())["id"]
    return {"external_id": vid, "permalink": f"https://youtube.com/shorts/{vid}"}

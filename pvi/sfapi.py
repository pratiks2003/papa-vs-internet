"""Salesforce REST client for the factory (org alias pvi). Auth from SF_AUTH_URL (force://client:secret:refresh@instance),
which is stored as a GitHub secret; on the Mac it falls back to `sf org display --target-org pvi`.
"""
from __future__ import annotations

import json
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Callable, Dict, Optional

from . import env

API = "v64.0"


class SalesforceError(RuntimeError):
    pass


def parse_auth_url(u: str) -> Dict[str, str]:
    u = (u or "").strip()
    if not u.startswith("force://"):
        raise SalesforceError("SF_AUTH_URL must start with force://")
    creds, instance = u[len("force://"):].rsplit("@", 1)
    parts = creds.split(":")
    if len(parts) < 3:
        raise SalesforceError("SF_AUTH_URL is malformed")
    client_id, client_secret, refresh = parts[0], parts[1], ":".join(parts[2:])
    if not instance.startswith("http"):
        instance = "https://" + instance
    return {"client_id": client_id, "client_secret": client_secret, "refresh_token": refresh, "instance": instance}


class Salesforce:
    def __init__(self, opener: Callable = None, token: Optional[str] = None, instance: Optional[str] = None):
        self.opener = opener or urllib.request.urlopen
        self.token, self.instance = token, instance

    def login(self) -> None:
        if self.token:
            return
        auth = env.get("SF_AUTH_URL")
        if not auth:
            out = subprocess.run(["sf", "org", "display", "--target-org", "pvi", "--json"], capture_output=True, text=True)
            r = json.loads(out.stdout or "{}").get("result", {})
            if not r.get("username", "").startswith("papavsinternet.official"):
                raise SalesforceError("not the pvi org")
            self.token, self.instance = r["accessToken"], r["instanceUrl"]
            return
        a = parse_auth_url(auth)
        body = {"grant_type": "refresh_token", "client_id": a["client_id"], "refresh_token": a["refresh_token"]}
        if a["client_secret"]:
            body["client_secret"] = a["client_secret"]
        req = urllib.request.Request(a["instance"] + "/services/oauth2/token", data=urllib.parse.urlencode(body).encode())
        with self.opener(req, timeout=30) as r:
            res = json.loads(r.read())
        self.token, self.instance = res["access_token"], res["instance_url"]

    def call(self, method: str, path: str, body: Any = None, retries: int = 3) -> Dict[str, Any]:
        self.login()
        url = f"{self.instance}/services/apexrest/pvi/v1/{path.lstrip('/')}"
        data = json.dumps(body).encode() if body is not None else None
        last = None
        for i in range(retries):
            req = urllib.request.Request(url, data=data, method=method, headers={
                "Authorization": f"Bearer {self.token}", "Content-Type": "application/json"})
            try:
                with self.opener(req, timeout=60) as r:
                    return json.loads(r.read() or b"{}")
            except urllib.error.HTTPError as e:
                msg = e.read().decode("utf-8", "replace")[:400]
                if e.code in (400, 401, 403, 404):
                    raise SalesforceError(f"{method} {path}: HTTP {e.code} {msg}")
                last = SalesforceError(f"{method} {path}: HTTP {e.code} {msg}")
            except urllib.error.URLError as e:
                last = SalesforceError(f"{method} {path}: {e}")
            time.sleep(3 * (i + 1))
        raise last

    def get(self, path: str) -> Dict[str, Any]:
        return self.call("GET", path)

    def post(self, path: str, body: Any = None) -> Dict[str, Any]:
        return self.call("POST", path, body if body is not None else {})

"""One-time YouTube sign-in for Papa vs Internet. Run on the Mac, in Terminal:

  python3 tools/youtube_auth.py                      # asks for client ID + secret (hidden input)
  python3 tools/youtube_auth.py client_secret.json   # or reads them from the downloaded JSON

Opens Google sign-in (choose the account that owns @papavsinternet). If Google shows a warning screen,
click Advanced -> Go to the app. Tick every permission box. Then it stores YT_CLIENT_ID, YT_CLIENT_SECRET
and YT_REFRESH_TOKEN as GitHub secrets with the gh CLI. No secret is ever printed.
Scopes: upload, read stats, analytics, comments.
Pattern copied from Unsent's tools/youtube_auth.py (OAuth installed-app flow with PKCE, loopback redirect).
"""

from __future__ import annotations

import base64
import getpass
import hashlib
import http.server
import json
import secrets
import subprocess
import sys
import threading
import urllib.parse
import urllib.request
import webbrowser

REPO = "pratiks2003/papa-vs-internet"
SCOPES = ("youtube.upload", "youtube.readonly", "yt-analytics.readonly", "youtube.force-ssl")
SCOPE = " ".join("https://www.googleapis.com/auth/" + s for s in SCOPES)


def load_client(argv: list[str]) -> tuple[str, str]:
    if len(argv) > 1:
        cfg = json.load(open(argv[1]))
        cfg = cfg.get("installed") or cfg.get("web") or {}
        return cfg["client_id"], cfg["client_secret"]
    cid = getpass.getpass("YouTube client ID (hidden): ").strip()
    csec = getpass.getpass("YouTube client secret (hidden): ").strip()
    return cid, csec


def auth_url(client_id: str, redirect: str, state: str, challenge: str) -> str:
    return "https://accounts.google.com/o/oauth2/v2/auth?" + urllib.parse.urlencode({
        "client_id": client_id, "redirect_uri": redirect, "response_type": "code", "scope": SCOPE,
        "access_type": "offline", "prompt": "consent", "state": state,
        "code_challenge": challenge, "code_challenge_method": "S256"})


def main(argv: list[str]) -> int:
    client_id, client_secret = load_client(argv)
    if not client_id.endswith(".apps.googleusercontent.com"):
        print("That client ID does not look right (it should end in .apps.googleusercontent.com).")
        return 1
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    state = secrets.token_urlsafe(16)
    result: dict = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            if q.get("state", [""])[0] == state and "code" in q:
                result["code"] = q["code"][0]
                msg = "Signed in. You can close this tab and go back to the terminal."
            else:
                result["error"] = q.get("error", ["unexpected response"])[0]
                msg = "Sign-in failed: " + result["error"]
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.end_headers()
            self.wfile.write(msg.encode())

        def log_message(self, *args):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    redirect = f"http://127.0.0.1:{server.server_port}"
    url = auth_url(client_id, redirect, state, challenge)
    threading.Thread(target=server.handle_request, daemon=True).start()
    print("Opening Google sign-in in your browser...")
    webbrowser.open(url)
    print("If it did not open, copy this link into your browser:\n" + url)
    while not result:
        threading.Event().wait(0.5)
    if "code" not in result:
        print("Sign-in failed:", result.get("error"))
        return 1
    body = urllib.parse.urlencode({"code": result["code"], "client_id": client_id, "client_secret": client_secret,
                                   "redirect_uri": redirect, "grant_type": "authorization_code",
                                   "code_verifier": verifier}).encode()
    try:
        with urllib.request.urlopen(urllib.request.Request("https://oauth2.googleapis.com/token", data=body),
                                    timeout=30) as r:
            tokens = json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        print("Token exchange failed:", e.code, e.read().decode()[:300])
        return 1
    granted = set(tokens.get("scope", "").split())
    missing = [s for s in SCOPES if "https://www.googleapis.com/auth/" + s not in granted]
    if missing:
        print("Some permission boxes were not ticked:", ", ".join(missing), "- run again and tick every box.")
        return 1
    refresh = tokens.get("refresh_token")
    if not refresh:
        print("Google returned no refresh token. Remove the app at myaccount.google.com/permissions and run again.")
        return 1
    for name, value in (("YT_CLIENT_ID", client_id), ("YT_CLIENT_SECRET", client_secret), ("YT_REFRESH_TOKEN", refresh)):
        done = subprocess.run(["gh", "secret", "set", name, "-R", REPO], input=value, text=True, capture_output=True)
        print(f"{name}: {'saved to GitHub' if done.returncode == 0 else 'FAILED - ' + done.stderr.strip()[:200]}")
    print("Done.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

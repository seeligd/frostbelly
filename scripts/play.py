#!/usr/bin/env python3
"""Uploads the signed Android bundle to Google Play. Usage: scripts/play.py [--track internal] [--notes "What's new"]

The app has to exist in the Play Console first; there is no way to create one from here. Signs in with a service account
that has been given access to the app: PLAY_KEY_PATH in scripts/play.local.env (never committed) names its JSON key."""
import argparse, base64, json, os, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PACKAGE = "net.dseelig.snowbelly"
BUNDLE = ROOT / "android/app/build/outputs/bundle/release/app-release.aab"
HOST = "https://androidpublisher.googleapis.com"


def b64(data): return base64.urlsafe_b64encode(data).rstrip(b"=")


def key():
    settings = ROOT / "scripts/play.local.env"
    if settings.exists():
        for line in settings.read_text().splitlines():
            name, _, value = line.strip().partition("=")
            if value and not name.startswith("#"): os.environ.setdefault(name, value.strip("\"'"))
    path = os.environ.get("PLAY_KEY_PATH") or sys.exit("Set PLAY_KEY_PATH in scripts/play.local.env to the service account's JSON key")
    return json.loads(Path(path).expanduser().read_text())


def assertion(k):
    now = int(time.time()); claims = {"iss": k["client_email"], "scope": "https://www.googleapis.com/auth/androidpublisher", "aud": k["token_uri"], "iat": now, "exp": now + 3600}
    text = b64(json.dumps({"alg": "RS256", "typ": "JWT"}).encode()) + b"." + b64(json.dumps(claims).encode())
    with tempfile.NamedTemporaryFile("w", suffix=".pem") as pem:       # readable only by this user, and gone straight after
        pem.write(k["private_key"]); pem.flush()
        return text + b"." + b64(subprocess.run(["openssl", "dgst", "-sha256", "-sign", pem.name], input=text, capture_output=True, check=True).stdout)


class Refused(Exception): pass


def send(url, method="GET", data=None, kind="application/json", token=None):
    r = urllib.request.Request(url, data=data, method=method, headers={"Content-Type": kind, **({"Authorization": "Bearer " + token} if token else {})})
    try:
        with urllib.request.urlopen(r, timeout=300) as a: return json.loads(a.read() or b"{}")
    except urllib.error.HTTPError as e: raise Refused(f"{method} {urllib.parse.urlparse(url).path}: {e.code}\n{e.read().decode()}") from None


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--track", default="internal", help="internal, or alpha for closed testing"); p.add_argument("--notes", default="")
    p.add_argument("--check", action="store_true", help="only check that Google lets this key reach the app"); a = p.parse_args()
    if a.track == "production": sys.exit("Production releases are made by hand in the Play Console.")
    if len(a.notes) > 500: sys.exit("Google Play allows 500 characters of notes.")
    k = key(); form = urllib.parse.urlencode({"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": assertion(k).decode()}).encode()
    token = send(k["token_uri"], "POST", form, "application/x-www-form-urlencoded")["access_token"]
    app = f"/androidpublisher/v3/applications/{PACKAGE}/edits"; call = lambda method, path, body=None: send(HOST + app + path, method, json.dumps(body).encode() if body is not None else None, token=token)
    edit = "/" + call("POST", "", {})["id"]
    if a.check: call("DELETE", edit); print("The key can reach", PACKAGE); return
    if not BUNDLE.exists(): sys.exit("No bundle: run scripts/android.sh bundle first")
    build = send(f"{HOST}/upload{app}{edit}/bundles?uploadType=media", "POST", BUNDLE.read_bytes(), "application/octet-stream", token)["versionCode"]

    def release(status):
        r = {"versionCodes": [str(build)], "status": status}
        if a.notes: r["releaseNotes"] = [{"language": "en-US", "text": a.notes}]
        call("PUT", f"{edit}/tracks/{a.track}", {"track": a.track, "releases": [r]}); call("POST", f"{edit}:commit")
    try: release("completed"); print(f"Build {build} is out to the {a.track} testers.")
    except Refused as e:
        if "draft app" not in str(e): raise
        release("draft"); print(f"Build {build} is a draft on the {a.track} track: roll it out in the Play Console.")       # all Play takes until the app's setup is finished


if __name__ == "__main__":
    try: main()
    except Refused as e: sys.exit(str(e))

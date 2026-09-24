#!/usr/bin/env python3
"""Ask App Store Connect about a build, using the stored API key.

    tools/asc-status.py            # the five most recent builds
    tools/asc-status.py 16         # just build 16

Signs its own ES256 JWT with openssl so there are no dependencies to install.
"""
import base64, json, os, subprocess, sys, time, urllib.request, urllib.error
from datetime import datetime

HOME = os.path.expanduser("~")
CFG = f"{HOME}/.appstoreconnect/private_keys/upload.json"
BUNDLE_ID = "dev.leandrop0x.foreground"

cfg = json.load(open(CFG))
KEY_ID, ISSUER = cfg["key_id"], cfg["issuer_id"]
KEY_PATH = f"{HOME}/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8"


def when(stamp: str) -> str:
    """App Store Connect's time, shown in this Mac's own time zone.

    Apple writes e.g. `2026-09-21T02:14:07.000-07:00`. Cutting it at 19
    characters dropped the `-07:00` and printed Pacific time as if it were
    local, so build 40's upload looked seven hours old. Parse the offset and
    convert instead.
    """
    if not stamp:
        return ""
    try:
        t = datetime.fromisoformat(stamp.replace("Z", "+00:00"))
    except ValueError:
        return stamp  # an unexpected shape: show it raw rather than guess
    if t.tzinfo is None:
        return t.strftime("%Y-%m-%d %H:%M:%S")
    return t.astimezone().strftime("%Y-%m-%d %H:%M:%S %Z")


def b64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def sign(msg: bytes) -> bytes:
    """ES256: openssl emits DER, JWT wants raw r||s at 32 bytes each."""
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", KEY_PATH],
                         input=msg, capture_output=True, check=True).stdout
    assert der[0] == 0x30
    i = 2 if der[1] < 0x80 else 3 + (der[1] & 0x7F) - 1
    out = b""
    for _ in range(2):
        assert der[i] == 0x02
        ln = der[i + 1]
        out += der[i + 2:i + 2 + ln].lstrip(b"\x00").rjust(32, b"\x00")
        i += 2 + ln
    return out


now = int(time.time())
signing_input = (
    f'{b64(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode())}.'
    f'{b64(json.dumps({"iss": ISSUER, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode())}'
).encode()
TOKEN = signing_input.decode() + "." + b64(sign(signing_input))


def get(path):
    req = urllib.request.Request(
        f"https://api.appstoreconnect.apple.com/v1/{path}",
        headers={"Authorization": f"Bearer {TOKEN}"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.load(e)


st, apps = get("apps?limit=20")
if st != 200:
    sys.exit(f"could not read apps: HTTP {st}")
app_id = next(a["id"] for a in apps["data"]
              if a["attributes"]["bundleId"] == BUNDLE_ID)

want = sys.argv[1] if len(sys.argv) > 1 else None
if want:
    # filter by version: the sort parameter is ignored by this endpoint, so
    # asking for a specific build is the only reliable way to find one
    st, b = get(f"builds?filter[app]={app_id}&filter[version]={want}&limit=1")
    rows = b.get("data", [])
    if not rows:
        print(f"build {want}: not visible yet (Apple takes a few minutes)")
        sys.exit(2)
    a = rows[0]["attributes"]
    print(f"build {want}: {a.get('processingState')}   "
          f"uploaded {when(a.get('uploadedDate', ''))}")
    sys.exit(0 if a.get("processingState") == "VALID" else 1)

st, b = get(f"apps/{app_id}/builds?limit=5")
for x in b.get("data", []):
    a = x["attributes"]
    print(f"  build {a['version']:>3}  {a.get('processingState')}   "
          f"{when(a.get('uploadedDate', ''))}")

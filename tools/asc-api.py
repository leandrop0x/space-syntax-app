#!/usr/bin/env python3
"""Small App Store Connect API client for the signing chores.

    tools/asc-api.py show                 # bundle id, its capabilities, profiles
    tools/asc-api.py enable-icloud        # add the iCloud capability
    tools/asc-api.py disable-icloud       # take it away again
    tools/asc-api.py make-profile NAME    # regenerate the App Store profile
    tools/asc-api.py make-profile-macos NAME PATH
                                           # regenerate the Developer ID (MAC_APP_DIRECT)
                                           # profile with every Developer ID Application
                                           # cert on the account, and save it to PATH
                                           # (e.g. app/macos/Runner/*.provisionprofile)
    tools/asc-api.py install NAME         # download a profile and install it

Exists so signing changes are scripted and reversible rather than a GUI ritual.
"""
import base64, json, os, subprocess, sys, time, urllib.request, urllib.error

HOME = os.path.expanduser("~")
cfg = json.load(open(f"{HOME}/.appstoreconnect/private_keys/upload.json"))
KEY_ID, ISSUER = cfg["key_id"], cfg["issuer_id"]
KEY_PATH = f"{HOME}/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8"
BUNDLE = "dev.leandrop0x.foreground"


def b64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def sign(msg: bytes) -> bytes:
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
si = (f'{b64(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode())}.'
      f'{b64(json.dumps({"iss": ISSUER, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}).encode())}'
      ).encode()
TOKEN = si.decode() + "." + b64(sign(si))


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(
        f"https://api.appstoreconnect.apple.com/v1/{path}", data=data, method=method,
        headers={"Authorization": f"Bearer {TOKEN}",
                 "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=40) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, {"raw": raw.decode(errors="replace")}


def bundle_id():
    st, b = call("GET", f"bundleIds?filter[identifier]={BUNDLE}&limit=1")
    if st != 200 or not b.get("data"):
        sys.exit(f"bundle id lookup failed: HTTP {st} {b}")
    return b["data"][0]["id"]


def errmsg(body):
    errs = body.get("errors") or []
    return "; ".join(e.get("detail", e.get("title", "?")) for e in errs) or body


def show():
    bid = bundle_id()
    print(f"bundle {BUNDLE}  ({bid})\n")
    st, inc = call("GET", f"bundleIds/{bid}?include=bundleIdCapabilities")
    caps = {"data": [x for x in inc.get("included", [])
                     if x.get("type") == "bundleIdCapabilities"]}
    print(f"capabilities (HTTP {st}):")
    for c in caps.get("data", []):
        a = c["attributes"]
        print(f"  {a.get('capabilityType'):32} {c['id']}")
        for s in (a.get("settings") or []):
            opts = ",".join(o.get("key", "") for o in (s.get("options") or []))
            print(f"      {s.get('key')}: {opts}")
    if not caps.get("data"):
        print("  (none)")

    st, profs = call("GET", "profiles?limit=50&include=bundleId")
    print(f"\nprofiles (HTTP {st}):")
    for p in profs.get("data", []):
        a = p["attributes"]
        rel = (p.get("relationships", {}).get("bundleId", {}).get("data") or {}).get("id")
        if rel and rel != bid:
            continue
        print(f"  {a.get('name'):45} {a.get('profileType'):22} "
              f"{a.get('profileState')}  exp {a.get('expirationDate', '')[:10]}  {p['id']}")


def set_icloud(on):
    bid = bundle_id()
    if on:
        st, b = call("POST", "bundleIdCapabilities", {
            "data": {
                "type": "bundleIdCapabilities",
                "attributes": {
                    "capabilityType": "ICLOUD",
                    # XCODE_5 = key-value store only, no CloudKit container.
                    # That is all pins and corrections need.
                    "settings": [{
                        "key": "ICLOUD_VERSION",
                        "options": [{"key": "XCODE_5"}],
                    }],
                },
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": bid}}
                },
            }
        })
        print(f"enable iCloud: HTTP {st}" + ("" if st in (200, 201) else f"  {errmsg(b)}"))
        sys.exit(0 if st in (200, 201) else 1)
    st, inc = call("GET", f"bundleIds/{bid}?include=bundleIdCapabilities")
    for c in [x for x in inc.get("included", [])
              if x.get("type") == "bundleIdCapabilities"]:
        if c["attributes"].get("capabilityType") == "ICLOUD":
            st2, b2 = call("DELETE", f"bundleIdCapabilities/{c['id']}")
            print(f"disable iCloud: HTTP {st2}")
            sys.exit(0 if st2 in (200, 204) else 1)
    print("iCloud capability was not enabled")


def make_profile(name):
    bid = bundle_id()
    st, certs = call("GET", "certificates?limit=50")
    dist = [c["id"] for c in certs.get("data", [])
            if c["attributes"].get("certificateType") in
            ("DISTRIBUTION", "IOS_DISTRIBUTION")]
    if not dist:
        sys.exit("no distribution certificate on the account")
    # a profile name must be unique, so clear any previous one of this name
    st, profs = call("GET", "profiles?limit=100")
    for p in profs.get("data", []):
        if p["attributes"].get("name") == name:
            call("DELETE", f"profiles/{p['id']}")
            print(f"removed the previous profile named {name!r}")
    st, b = call("POST", "profiles", {
        "data": {
            "type": "profiles",
            "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
            "relationships": {
                "bundleId": {"data": {"type": "bundleIds", "id": bid}},
                "certificates": {"data": [{"type": "certificates", "id": c}
                                          for c in dist]},
            },
        }
    })
    print(f"create profile: HTTP {st}" + ("" if st in (200, 201) else f"  {errmsg(b)}"))
    sys.exit(0 if st in (200, 201) else 1)


def make_macos_profile(name, path):
    """Regenerate a MAC_APP_DIRECT (Developer ID) profile with EVERY Developer
    ID Application cert on the account — not just whichever machine's cert
    happened to be current when the profile was last made. A profile that
    lists only one machine's cert makes every OTHER machine's signature fail
    AMFI's "No matching profile found" at launch (amfid -413), silently:
    codesign, notarization and spctl all accept it, because none of them
    check the signing cert against the profile's list — only AMFI does, at
    launch. Saves the new profile's raw content straight to [path] (the repo
    copy), not Xcode's UserData folder — a Developer ID / MAC_APP_DIRECT
    profile is not device-scoped, so there is nothing else to route it through.
    """
    bid = bundle_id()
    st, certs = call("GET", "certificates?limit=50")
    dev_id = [c["id"] for c in certs.get("data", [])
              if c["attributes"].get("certificateType", "").startswith("DEVELOPER_ID_APPLICATION")]
    if not dev_id:
        sys.exit("no Developer ID Application certificate on the account")
    print(f"including {len(dev_id)} Developer ID Application certificate(s): {dev_id}")
    st, profs = call("GET", "profiles?limit=100")
    for p in profs.get("data", []):
        if p["attributes"].get("name") == name:
            call("DELETE", f"profiles/{p['id']}")
            print(f"removed the previous profile named {name!r}")
    st, b = call("POST", "profiles", {
        "data": {
            "type": "profiles",
            "attributes": {"name": name, "profileType": "MAC_APP_DIRECT"},
            "relationships": {
                "bundleId": {"data": {"type": "bundleIds", "id": bid}},
                "certificates": {"data": [{"type": "certificates", "id": c}
                                          for c in dev_id]},
            },
        }
    })
    if st not in (200, 201):
        sys.exit(f"create profile: HTTP {st}  {errmsg(b)}")
    content = base64.b64decode(b["data"]["attributes"]["profileContent"])
    with open(path, "wb") as f:
        f.write(content)
    print(f"create profile: HTTP {st} -> wrote {path}")


def install(name):
    st, profs = call("GET", "profiles?limit=100")
    hit = next((p for p in profs.get("data", [])
                if p["attributes"].get("name") == name), None)
    if not hit:
        sys.exit(f"no profile named {name!r}")
    content = base64.b64decode(hit["attributes"]["profileContent"])
    uuid = hit["attributes"].get("uuid")
    dest = f"{HOME}/Library/Developer/Xcode/UserData/Provisioning Profiles"
    os.makedirs(dest, exist_ok=True)
    path = f"{dest}/{uuid}.mobileprovision"
    open(path, "wb").write(content)
    print(f"installed {name!r} -> {path}")


cmd = sys.argv[1] if len(sys.argv) > 1 else "show"
if cmd == "show":
    show()
elif cmd == "enable-icloud":
    set_icloud(True)
elif cmd == "disable-icloud":
    set_icloud(False)
elif cmd == "make-profile":
    make_profile(sys.argv[2])
elif cmd == "make-profile-macos":
    make_macos_profile(sys.argv[2], sys.argv[3])
elif cmd == "install":
    install(sys.argv[2])
else:
    sys.exit(__doc__)

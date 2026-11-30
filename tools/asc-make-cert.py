#!/usr/bin/env python3
"""Create a signing certificate for THIS machine via the ASC API.

    tools/asc-make-cert.py                  # Apple Distribution (App Store / TestFlight)
    tools/asc-make-cert.py developer-id     # Developer ID Application (direct / notarised)

developer-id is the correct request, and Apple refuses it: creating a
Developer ID certificate needs the Account Holder role, which no API key
can hold (HTTP 403, 2026-09-18). Kept so the request shape is on record;
mint those in Xcode (legacy type, expires with the old intermediate on
1 Feb 2027) or at developer.apple.com (choose the G2 sub-CA, five years).

Generates a private key locally (it never leaves this Mac), asks App Store
Connect to issue a distribution certificate for it, and installs both into the
login keychain. Companion to asc-api.py, which can then regenerate the App
Store profile to include every distribution certificate on the account — so
each machine signs with its own key and nobody ever exports a .p12.
"""
import base64, json, os, shutil, subprocess, sys, tempfile, time, urllib.request, urllib.error

HOME = os.path.expanduser("~")
cfg = json.load(open(f"{HOME}/.appstoreconnect/private_keys/upload.json"))
KEY_ID, ISSUER = cfg["key_id"], cfg["issuer_id"]
KEY_PATH = f"{HOME}/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8"

# Developer ID must be the G2 type: certificates issued under Apple's original
# Developer ID intermediate expire when that intermediate does (1 Feb 2027),
# not five years out. See docs/HANDOFF.md.
KINDS = {
    "distribution": ("DISTRIBUTION", "SpaceSyntaxApp distribution"),
    "developer-id": ("DEVELOPER_ID_APPLICATION_G2", "SpaceSyntaxApp Developer ID"),
}
KIND = (sys.argv[1] if len(sys.argv) > 1 else "distribution").lower()
if KIND not in KINDS:
    sys.exit(f"unknown kind {KIND!r} — choose one of: {', '.join(KINDS)}")
CERT_TYPE, CERT_CN = KINDS[KIND]
if KIND == "developer-id":
    print("note: Apple refuses Developer ID creation without the Account Holder role "
          "(HTTP 403 as of 2026-09-18) - expect this to fail; use Xcode or the portal.",
          file=sys.stderr)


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


work = tempfile.mkdtemp(prefix="asc-cert-")
key_pem = f"{work}/dist.key"
csr_pem = f"{work}/dist.csr"
try:
    subprocess.run(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes",
                    "-keyout", key_pem, "-out", csr_pem,
                    "-subj", f"/CN={CERT_CN}/O=LEANDRO NICHOLAS POCO"],
                   check=True, capture_output=True)

    st, b = call("POST", "certificates", {
        "data": {
            "type": "certificates",
            "attributes": {
                "certificateType": CERT_TYPE,
                "csrContent": open(csr_pem).read(),
            },
        }
    })
    if st not in (200, 201):
        errs = b.get("errors") or []
        detail = "; ".join(e.get("detail", e.get("title", "?")) for e in errs) or b
        sys.exit(f"certificate request failed: HTTP {st}  {detail}")

    attrs = b["data"]["attributes"]
    cert_der = base64.b64decode(attrs["certificateContent"])
    cert_path = f"{work}/dist.cer"
    open(cert_path, "wb").write(cert_der)
    print(f"issued: {attrs.get('name')}  serial {attrs.get('serialNumber')}  "
          f"expires {attrs.get('expirationDate', '')[:10]}")

    # Into the login keychain, with ONLY /usr/bin/codesign allowed to use the key untended.
    kc = f"{HOME}/Library/Keychains/login.keychain-db"
    subprocess.run(["security", "import", key_pem, "-k", kc,
                    "-T", "/usr/bin/codesign"], check=True)
    subprocess.run(["security", "import", cert_path, "-k", kc], check=True)
    print("installed into the login keychain")
finally:
    shutil.rmtree(work, ignore_errors=True)
subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"])

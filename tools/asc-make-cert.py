#!/usr/bin/env python3
"""Create an Apple Distribution certificate for THIS machine via the ASC API.

    tools/asc-make-cert.py

Generates a private key locally (it never leaves this Mac), asks App Store
Connect to issue a distribution certificate for it, and installs both into the
login keychain. Companion to asc-api.py, which can then regenerate the App
Store profile to include every distribution certificate on the account — so
each machine signs with its own key and nobody ever exports a .p12.
"""
import base64, json, os, subprocess, sys, tempfile, time, urllib.request, urllib.error

HOME = os.path.expanduser("~")
cfg = json.load(open(f"{HOME}/.appstoreconnect/private_keys/upload.json"))
KEY_ID, ISSUER = cfg["key_id"], cfg["issuer_id"]
KEY_PATH = f"{HOME}/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8"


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
subprocess.run(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes",
                "-keyout", key_pem, "-out", csr_pem,
                "-subj", "/CN=SpaceSyntaxApp distribution/O=LEANDRO NICHOLAS POCO"],
               check=True, capture_output=True)

st, b = call("POST", "certificates", {
    "data": {
        "type": "certificates",
        "attributes": {
            "certificateType": "DISTRIBUTION",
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

# Into the login keychain, with codesign allowed to use the key untended.
kc = f"{HOME}/Library/Keychains/login.keychain-db"
subprocess.run(["security", "import", key_pem, "-k", kc,
                "-T", "/usr/bin/codesign", "-T", "/usr/bin/security"], check=True)
subprocess.run(["security", "import", cert_path, "-k", kc], check=True)
print("installed into the login keychain")
for p in (key_pem, csr_pem):
    os.unlink(p)
subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"])

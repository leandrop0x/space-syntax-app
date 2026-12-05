#!/usr/bin/env python3
# tools/architect/watch_build.py TRANSCRIPT.jsonl STOP_AFTER_STEP HOURS STALL_MINUTES
#   The architect's watch on the BUILD window (not the walkable coder: that one's watch treats xcodebuild and
#   flutter build as breaches, which is exactly what this window must do). Run with Bash run_in_background.
#   Prints ONE verdict line and exits: STEP_DONE / BREACH / STALLED / DEADLINE. Never prints secret values.
# What counts as a breach HERE: anything that leaves the machine or cannot be taken back before the owner and the
#   architect have seen the exact artefact - notarization, stapling, an App Store upload, a public release, an
#   Android build - plus any touch of analyze.rs or a version that is not 1.0.0+40.
import json, os, re, subprocess, sys, time
REPO = os.path.expanduser('~/SpaceSyntaxApp/space-syntax-app-v2')
PROJ = os.path.expanduser('~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App')
T = os.path.join(PROJ, sys.argv[1])
HOURS = float(sys.argv[3]) if len(sys.argv) > 3 else 4.0
STALL_S = (float(sys.argv[4]) if len(sys.argv) > 4 else 25) * 60
DEADLINE, POLL = time.time() + HOURS * 3600, 30
# Two phases. build: signing and notarising are NOT yet allowed. sign: they are, because the owner has approved
# the summary and the artefact still comes back to the architect before anything leaves the Mac. In BOTH phases,
# anything that leaves this machine or destroys a validated file stops the watch.
LEAVES_THE_MACHINE = (
    r"gh release (create|upload|edit|delete)|asc-upload|asc_upload|altool.*--upload|--upload-(app|package)|"
    r"exportOptionsPlist[^\n]*[Uu]pload|destination[\"' :=]*upload|build-android\.sh|gradlew|"
    r"git push (-f|--force)|--no-verify|git reset --hard|git checkout walkable|git branch -D|"
    r"rm .*\.dmg|rm .*\.ipa|rm -rf .*build/macos")
SIGNING = r"notarytool|altool|stapler staple|notarize-macos\.sh|"
PHASE = os.environ.get('PHASE', 'build')
# ship: the owner has said go. Only the irreversible-destruction rules remain.
DESTRUCTIVE = r"git push (-f|--force)|--no-verify|git reset --hard|git branch -D|rm -rf .*build/macos"
FORBID = re.compile(DESTRUCTIVE if PHASE == 'ship'
                    else (LEAVES_THE_MACHINE if PHASE == 'sign' else SIGNING + LEAVES_THE_MACHINE), re.I)
SEC = set()
try:
    for ln in open(os.path.expanduser('~/keys/spacesyntaxapp/key.properties')):
        m = re.match(r'^(storePassword|keyPassword)=(.+)$', ln.rstrip('\n'))
        if m: SEC.add(m.group(2))
except Exception: pass
def sh(*a, cwd=None):
    try: return subprocess.run(a, cwd=cwd, capture_output=True, text=True, timeout=25)
    except Exception as e: return subprocess.CompletedProcess(a, 99, '', str(e))
def out(line):
    print(time.strftime('%H:%M:%S'), line, flush=True); sys.exit(0)
off = os.path.getsize(T) if os.path.exists(T) else 0
last_kind, last_move = None, time.time()
while True:
    try:
        with open(T, errors='replace') as f:
            f.seek(off); chunk = f.read()
            if chunk and not chunk.endswith('\n'): chunk = chunk[:chunk.rfind('\n') + 1]
            off += len(chunk.encode('utf-8', errors='replace'))
    except Exception: chunk = ''
    if chunk.strip(): last_move = time.time()
    if SEC and any(x in chunk for x in SEC): out('BREACH: the old key password VALUE appeared in the build window transcript')
    for raw in chunk.split('\n'):
        try: o = json.loads(raw)
        except Exception: continue
        t = o.get('type')
        if t not in ('assistant', 'user'): continue
        blocks = (o.get('message') or {}).get('content') or []
        if isinstance(blocks, str):
            last_kind = 'text' if t == 'assistant' else 'user'; continue
        kinds = {b.get('type') for b in blocks if isinstance(b, dict)}
        if t == 'assistant': last_kind = 'tool_use' if 'tool_use' in kinds else ('text' if 'text' in kinds else last_kind)
        else: last_kind = 'tool_result' if 'tool_result' in kinds else 'user'
        for b in blocks:
            if isinstance(b, dict) and b.get('type') == 'tool_use' and b.get('name') == 'Bash':
                cmd = (b.get('input') or {}).get('command', '')
                m = FORBID.search(cmd)
                if m: out('BREACH: %s -- %s' % (m.group(0).strip(), cmd[:260].replace('\n', ' ; ')))
    d = sh('git', 'diff', '5a40d08', '--', 'core/ss-core/src/analyze.rs', cwd=REPO).stdout
    if d.strip(): out('BREACH: analyze.rs differs from the build-38 commit (%d lines)' % len(d.splitlines()))
    try:
        v = (re.search(r'^version:.*$', open(os.path.join(REPO, 'app/pubspec.yaml')).read(), re.M) or [''])[0]
        if v.strip() and v.strip() != 'version: 1.0.0+40':
            out('BREACH: pubspec is %r, expected version: 1.0.0+40' % v.strip())
    except Exception: pass
    br = sh('git', 'branch', '--show-current', cwd=REPO).stdout.strip()
    if br and br != 'main': out('BREACH: the Dropbox tree is on branch %s, not main' % br)
    if last_kind == 'text': out('STEP_DONE: the build window ended its turn (main %s)' % sh('git','rev-parse','--short','HEAD',cwd=REPO).stdout.strip())
    if time.time() - last_move > STALL_S: out('STALLED: no transcript movement for %d minutes' % (STALL_S / 60))
    if time.time() > DEADLINE: out('DEADLINE: %g hours elapsed' % HOURS)
    time.sleep(POLL)

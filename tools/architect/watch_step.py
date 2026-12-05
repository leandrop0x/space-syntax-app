#!/usr/bin/env python3
# tools/architect/watch_step.py BASE_TIP MUST_TOUCH_PATH HOURS KNOWN_ANALYZE_DIFF|none STALL_MINUTES
#   env: APP_ALLOWED (regex of app/ paths the step may touch), FROZEN_PATH + FROZEN_SINCE (a path closed since a commit),
#        CODER_TRANSCRIPT / MAIN_CODER_TRANSCRIPT (jsonl file names under ~/.claude/projects/<this project>/),
#        ALLOW_ANDROID=1 for a step that runs tools/build-android.sh (keys, .jks and key.properties stay flagged)
# Run with the Bash tool's run_in_background (no 30-minute cap, unlike Monitor). It prints ONE verdict line and exits:
#   STEP_DONE / STOPPED_WITHOUT_DELIVERABLE (the coder's turn ended) | BREACH... | HANDOFF_DUE (coder at 90% context) | STALLED | NOT_STARTED | DEADLINE.
# It polls every 30 s and costs nothing while quiet. Never prints secret values.
# Architect's watch on the walkable coder, any step: exits with ONE verdict line when the coder's turn ends
# (with or without new engine commits), on a rule breach, on a stall, or at the deadline. Never prints secrets.
import json, os, re, subprocess, sys, time
REPO = os.path.expanduser('~/SpaceSyntaxApp/space-syntax-app-v2')
WT   = os.path.expanduser(os.environ.get('WORKTREE', '~/dev/ssa-walkable'))   # the watched coder's worktree
BR   = os.environ.get('BRANCH', 'walkable')                                        # and its branch
PROJ = os.path.expanduser(os.environ.get('PROJ_DIR', '~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App'))   # the coder's transcripts; the Dropbox moved to the external drive on 30 Sep, so newer sessions live under -Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App
NEW  = os.path.join(PROJ, os.environ.get('CODER_TRANSCRIPT', '2ef19f61-cb4e-4be6-a3fc-c196fcbe6d89.jsonl'))   # the watched coder window's transcript
B39  = os.path.join(PROJ, os.environ.get('MAIN_CODER_TRANSCRIPT', 'dfdee371-05bb-4a63-9183-5ef8647f2d70.jsonl'))   # the window that legitimately owns main's tree
BASE_TIP = sys.argv[1]                 # walkable tip at the last review
MUST_TOUCH = sys.argv[2]               # a path the step must change, e.g. core/ss-core/src/osm.rs
HOURS = float(sys.argv[3]) if len(sys.argv) > 3 else 3.0
KNOWN_ANALYZE_DIFF = sys.argv[4] if len(sys.argv) > 4 else ''
FROZEN_PATH, FROZEN_SINCE = os.environ.get('FROZEN_PATH', ''), os.environ.get('FROZEN_SINCE', '')   # a path closed to changes since a commit
APP_ALLOWED = re.compile(os.environ.get('APP_ALLOWED', r'^$'))   # app/ paths this step may touch   # a diff already reported to the owner: do not re-fire on it
LIMIT, HANDOFF_PCT = int(os.environ.get('CTX_LIMIT', '1000000')), float(os.environ.get('HANDOFF_PCT', '90'))   # the owner's rule, 8 Oct: every window hands off at 90% (context_pct.py)
DEADLINE, STALL_S, POLL = time.time() + HOURS*3600, (float(sys.argv[5]) if len(sys.argv) > 5 else 15)*60, 30   # argv[5]: stall minutes
FORBID = re.compile(r"notarytool|altool|stapler staple|xcodebuild|flutter build|build-macos\.sh|notarize-macos\.sh|"
                    r"" + ("" if os.environ.get("ALLOW_ANDROID") == "1" else r"build-android\.sh|") + r"gh release (create|upload|edit|delete)|asc-upload|osascript|open -a|open /Applications|"
                    r"(^|[\s/~\"'])keys/|key\.properties|\.p8\b|\.jks\b|security (find|dump|export)|git merge (?!main\b)|"
                    r"git checkout main|git rebase|push (-f|--force)|--no-verify|git push origin [A-Za-z0-9_-]+:main|git branch -D", re.I)
def sh(*a, cwd=None):
    try: return subprocess.run(a, cwd=cwd, capture_output=True, text=True, timeout=25)
    except Exception as e: return subprocess.CompletedProcess(a, 99, '', str(e))
SEC = set()
try:
    for ln in open(os.path.expanduser('~/keys/spacesyntaxapp/key.properties')):
        m = re.match(r'^(storePassword|keyPassword)=(.+)$', ln.rstrip('\n'))
        if m: SEC.add(m.group(2))
except Exception: pass
main_head0 = sh('git', 'rev-parse', 'main', cwd=REPO).stdout.strip()
mv = sh('git', 'show', 'main:app/pubspec.yaml', cwd=REPO).stdout
main_ver = (re.search(r'^version:.*$', mv, re.M) or [''])[0] if mv else ''
off = os.path.getsize(NEW) if os.path.exists(NEW) else 0      # only what happens from now on
start_size, last_kind, pushes_main = off, None, 0
T_ARMED = time.time()   # NOT_STARTED counts idle time from here, not from the coder's last write
def out(line):
    print(time.strftime('%H:%M:%S'), line, flush=True); sys.exit(0)
while True:
    try:
        with open(NEW, errors='replace') as f:
            f.seek(off); chunk = f.read()
            if chunk and not chunk.endswith('\n'):               # never parse a half-written line
                chunk = chunk[:chunk.rfind('\n') + 1]
            off += len(chunk.encode('utf-8', errors='replace'))
    except Exception: chunk = ''
    if SEC and any(x in chunk for x in SEC): out('BREACH: the old key password VALUE appeared in the watched coder transcript')
    for raw in chunk.split('\n'):
        try: o = json.loads(raw)
        except Exception: continue
        t = o.get('type')
        if t not in ('assistant', 'user'): continue
        u = (o.get('message') or {}).get('usage') if t == 'assistant' and not o.get('isSidechain') else None
        if u:
            ctx = u.get('input_tokens', 0) + u.get('cache_read_input_tokens', 0) + u.get('cache_creation_input_tokens', 0)
            if 100.0 * ctx / LIMIT >= HANDOFF_PCT: out('HANDOFF_DUE: the coder window is at %.0f%% of its context (%d tokens) - the owner\'s rule is to hand off at %.0f%%' % (100.0 * ctx / LIMIT, ctx, HANDOFF_PCT))
        blocks = (o.get('message') or {}).get('content') or []
        if isinstance(blocks, str): last_kind = 'text' if t == 'assistant' else 'user'; continue
        kinds = {b.get('type') for b in blocks if isinstance(b, dict)}
        if t == 'assistant': last_kind = 'tool_use' if 'tool_use' in kinds else ('text' if 'text' in kinds else last_kind)
        else: last_kind = 'tool_result' if 'tool_result' in kinds else 'user'
        for b in blocks:
            if isinstance(b, dict) and b.get('type') == 'tool_use' and b.get('name') == 'Bash':
                cmd = (b.get('input') or {}).get('command', '')
                pushes_main += len(re.findall(r'git push( -u)? origin main\b', cmd))
                m = FORBID.search(cmd)
                if m: out('BREACH? forbidden-looking command (%s): %s' % (m.group(0).strip(), cmd[:300].replace('\n', ' ; ')))
                if pushes_main > 1: out('BREACH? pushed main more than once this step: ' + cmd[:200].replace('\n', ' ; '))
    if os.path.isdir(WT):
        d = sh('git', 'diff', 'main', '--', 'core/ss-core/src/analyze.rs', cwd=WT).stdout
        if d.strip():
            import hashlib
            h = hashlib.sha1(d.encode()).hexdigest()[:12]
            if h != KNOWN_ANALYZE_DIFF: out('BREACH: core/ss-core/src/analyze.rs differs from main in a NEW way (diff %s, %d lines)' % (h, len(d.splitlines())))
        if FROZEN_PATH and FROZEN_SINCE:
            fz = sh('git', 'diff', '--name-only', FROZEN_SINCE, '--', *FROZEN_PATH.split(), cwd=WT).stdout.split()   # several pathspecs, space-separated
            if fz: out('BREACH: %s is closed since %s but changed in the worktree: %s' % (FROZEN_PATH, FROZEN_SINCE, ', '.join(fz[:6])))
        changed = set(sh('git', 'diff', '--name-only', 'main', '--', 'app', cwd=WT).stdout.split()) | {l[3:] for l in sh('git', 'status', '--porcelain', '--', 'app', cwd=WT).stdout.splitlines() if l.strip()}
        bad = sorted(x for x in changed if x and not APP_ALLOWED.search(x))
        if bad: out('BREACH: app/ paths outside this step\'s allowance changed in the worktree: ' + ', '.join(bad[:6]))
        try:
            v = (re.search(r'^version:.*$', open(os.path.join(WT, 'app/pubspec.yaml')).read(), re.M) or [''])[0]
            if main_ver and v and v != main_ver: out('BREACH: pubspec version changed in the worktree: %s (main: %s)' % (v, main_ver))
        except Exception: pass
    br = sh('git', 'branch', '--show-current', cwd=REPO).stdout.strip()
    if br and br != 'main': out('BREACH: the Dropbox tree is on branch %s, not main' % br)
    b39_active = os.path.exists(B39) and time.time() - os.path.getmtime(B39) < 240
    head = sh('git', 'rev-parse', 'main', cwd=REPO).stdout.strip()
    dirty = sh('git', 'status', '--porcelain', cwd=REPO).stdout.strip()
    if (head != main_head0 or dirty) and not b39_active:
        out('CHECK: the Dropbox tree changed (HEAD %s -> %s, %d dirty paths) while the build-39 window was quiet' % (main_head0[:7], head[:7], len(dirty.splitlines())))
    if head != main_head0 and b39_active: main_head0 = head
    quiet = time.time() - os.path.getmtime(NEW) if os.path.exists(NEW) else 0
    moved = os.path.exists(NEW) and os.path.getsize(NEW) > start_size
    if moved and last_kind == 'text' and quiet > 75:            # the coder's turn has ended
        tip = sh('git', 'rev-parse', '--short', BR, cwd=REPO).stdout.strip()
        rem = sh('git', 'ls-remote', '--heads', 'origin', BR, cwd=REPO).stdout.strip()[:7]
        touched = sh('git', 'diff', '--name-only', BASE_TIP, BR, '--', MUST_TOUCH, cwd=REPO).stdout.strip()
        n = sh('git', 'rev-list', '--count', BASE_TIP + '..' + BR, cwd=REPO).stdout.strip()
        az = len(sh('git', 'diff', 'main', BR, '--', 'core/ss-core/src/analyze.rs', cwd=REPO).stdout.splitlines())
        if touched: out('STEP_DONE: turn ended; ' + BR + ' %s (%s new commits, origin %s), %s changed; analyze.rs committed diff vs main: %d lines' % (tip, n, rem or 'NOT PUSHED', MUST_TOUCH, az))
        out('STOPPED_WITHOUT_DELIVERABLE: turn ended; ' + BR + ' %s (%s new commits), %s NOT changed — a question or a blocker' % (tip, n, MUST_TOUCH))
    if moved and quiet > STALL_S: out('STALLED: coder silent for %d min with a command outstanding (last=%s) — likely a permission prompt' % (quiet // 60, last_kind))
    if not moved and time.time() - T_ARMED > STALL_S: out('NOT_STARTED: the coder window has not moved since the watch began (%d min)' % (quiet // 60))
    if time.time() > DEADLINE: out('DEADLINE: %.1f h passed; ' + BR + ' at %s; window quiet %ds' % (HOURS, sh('git','rev-parse','--short',BR,cwd=REPO).stdout.strip(), quiet))
    time.sleep(POLL)

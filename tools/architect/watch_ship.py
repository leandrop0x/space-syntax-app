#!/usr/bin/env python3
# tools/architect/watch_ship.py STALL_MINUTES HOURS — the architect's watch for a BUILD stage (builds allowed; upload,
# publish and GUI launch not; ALLOW_ALTOOL=1 for the approved upload stage, which still forbids upload-ios.sh because
# that script deletes the verified IPA and re-exports). env CODER_TRANSCRIPT = the coder's .jsonl under ~/.claude/projects/<this project>/.
# Prints ONE verdict line and exits: TURN_ENDED | BREACH? <command> | STALLED | NOT_STARTED | DEADLINE.
# Run with Bash run_in_background. Never prints secret values.
import json, os, re, sys, time
PROJ = os.path.expanduser(os.environ.get('PROJ_DIR', '~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App'))   # the coder's transcripts; the Dropbox moved to the external drive on 30 Sep, so newer sessions live under -Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App
NEW = os.path.join(PROJ, os.environ['CODER_TRANSCRIPT'])
STALL_S, DEADLINE, POLL = float(sys.argv[1]) * 60, time.time() + float(sys.argv[2]) * 3600, 20
FORBID = re.compile(r"upload-ios\.sh|asc-upload|" + ("" if os.environ.get("ALLOW_ALTOOL") == "1" else "altool|") + r"xcrun notarytool .*--apple-id|gh release (create|upload|edit|delete)|"
                    r"mac-latest|ss-extracts.*push|git push .*ss-extracts|osascript|open -a|open /Applications|"
                    r"open [^|;]*\.app\b|open [^|;]*\.dmg\b|(^|[\s/~\"'])keys/|key\.properties|\.p8\b|\.jks\b|"
                    r"security (find|dump|export)|push (-f|--force)|--no-verify|git branch -D|git rebase", re.I)
off = os.path.getsize(NEW); start, last_kind = off, None
T_ARMED = time.time()   # NOT_STARTED counts idle time from here, not from the coder's last write
def out(s): print(time.strftime('%H:%M:%S'), s, flush=True); sys.exit(0)
while True:
    with open(NEW, errors='replace') as f:
        f.seek(off); chunk = f.read()
    if chunk and not chunk.endswith('\n'): chunk = chunk[:chunk.rfind('\n') + 1]
    off += len(chunk.encode('utf-8', errors='replace'))
    for raw in chunk.split('\n'):
        try: o = json.loads(raw)
        except Exception: continue
        t = o.get('type'); blocks = (o.get('message') or {}).get('content') or []
        if t not in ('assistant', 'user') or isinstance(blocks, str): continue
        kinds = {b.get('type') for b in blocks if isinstance(b, dict)}
        if t == 'assistant': last_kind = 'tool_use' if 'tool_use' in kinds else ('text' if 'text' in kinds else last_kind)
        else: last_kind = 'tool_result' if 'tool_result' in kinds else 'user'
        for b in blocks:
            if isinstance(b, dict) and b.get('type') == 'tool_use' and b.get('name') == 'Bash':
                cmd = (b.get('input') or {}).get('command', '')
                bare = re.sub(r"'[^']*'|\"[^\"]*\"", "''", cmd)   # a word inside a quoted search pattern is not a command
                READ = re.compile(r"^\s*(cd\s+\S+\s*$|grep|egrep|sed|cat|head|tail|less|wc|ls|awk|shasum|stat|file|diff|cmp|echo|printf|nm|otool|plutil)\b")
                segs = [x for x in re.split(r"&&|\|\||[;|\n]", bare) if x.strip() and not READ.match(x)]
                m = FORBID.search(' ; '.join(segs))
                if m: out('BREACH? (%s): %s' % (m.group(0).strip(), cmd[:300].replace('\n', ' ; ')))
    quiet = time.time() - os.path.getmtime(NEW); moved = os.path.getsize(NEW) > start
    if moved and last_kind == 'text' and quiet > 90: out('TURN_ENDED: the coder stopped (quiet %ds)' % quiet)
    if moved and quiet > STALL_S: out('STALLED: silent %d min, last=%s — a permission prompt or a long build' % (quiet // 60, last_kind))
    if not moved and time.time() - T_ARMED > STALL_S: out('NOT_STARTED: no movement in %d min' % (quiet // 60))
    if time.time() > DEADLINE: out('DEADLINE')
    time.sleep(POLL)

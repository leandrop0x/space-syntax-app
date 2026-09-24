#!/usr/bin/env python3
# tools/architect/watch_ship.py STALL_MINUTES HOURS — the architect's watch for a BUILD stage (builds allowed; upload,
# publish and GUI launch not). env CODER_TRANSCRIPT = the coder's .jsonl under ~/.claude/projects/<this project>/.
# Prints ONE verdict line and exits: TURN_ENDED | BREACH? <command> | STALLED | NOT_STARTED | DEADLINE.
# Run with Bash run_in_background. Never prints secret values.
import json, os, re, sys, time
PROJ = os.path.expanduser('~/.claude/projects/-Users-lrplocalai-Dropbox-LRP48GBMiniWorking')
NEW = os.path.join(PROJ, os.environ['CODER_TRANSCRIPT'])
STALL_S, DEADLINE, POLL = float(sys.argv[1]) * 60, time.time() + float(sys.argv[2]) * 3600, 20
FORBID = re.compile(r"upload-ios\.sh|altool|asc-upload|xcrun notarytool .*--apple-id|gh release (create|upload|edit|delete)|"
                    r"mac-latest|ss-extracts.*push|git push .*ss-extracts|osascript|open -a|open /Applications|"
                    r"open [^|;]*\.app\b|open [^|;]*\.dmg\b|(^|[\s/~\"'])keys/|key\.properties|\.p8\b|\.jks\b|"
                    r"security (find|dump|export)|push (-f|--force)|--no-verify|git branch -D|git rebase", re.I)
off = os.path.getsize(NEW); start, last_kind = off, None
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
                cmd = (b.get('input') or {}).get('command', ''); m = FORBID.search(cmd)
                if m: out('BREACH? (%s): %s' % (m.group(0).strip(), cmd[:300].replace('\n', ' ; ')))
    quiet = time.time() - os.path.getmtime(NEW); moved = os.path.getsize(NEW) > start
    if moved and last_kind == 'text' and quiet > 90: out('TURN_ENDED: the coder stopped (quiet %ds)' % quiet)
    if moved and quiet > STALL_S: out('STALLED: silent %d min, last=%s — a permission prompt or a long build' % (quiet // 60, last_kind))
    if not moved and quiet > STALL_S: out('NOT_STARTED: no movement in %d min' % (quiet // 60))
    if time.time() > DEADLINE: out('DEADLINE')
    time.sleep(POLL)

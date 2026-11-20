#!/usr/bin/env python3
# tools/architect/context_pct.py [TRANSCRIPT.jsonl ...]
# How full each window's context is, read from its own transcript: the last main-thread turn's
# input + cache-read + cache-creation tokens, over the window size (CTX_LIMIT, default 1,000,000 —
# measured 8 Oct 2026: the windows that handed off at "78%" and "81%" had last turns of 793k and 846k).
# With no arguments it lists the six newest transcripts in this project's session folder.
# The owner's rule (8 Oct 2026): every window — architect and coders — hands off at 90%.
import glob, json, os, sys
PROJ = os.path.expanduser(os.environ.get('PROJ_DIR', '~/.claude/projects/-Volumes-LRP-48GB-M4Pro-Dock-Dropbox-SoftwareDevelopment-Space-Syntax-App'))
LIMIT = int(os.environ.get('CTX_LIMIT', '1000000'))
HANDOFF = float(os.environ.get('HANDOFF_PCT', '90'))

def context_tokens(path):
    """(tokens, model) of the last main-thread assistant turn, or (0, None)."""
    last, model = None, None
    with open(path, errors='replace') as f:
        for raw in f:
            try: o = json.loads(raw)
            except Exception: continue
            if o.get('type') != 'assistant' or o.get('isSidechain'): continue
            m = o.get('message') or {}
            if m.get('usage'): last, model = m['usage'], m.get('model')
    if not last: return 0, None
    return last.get('input_tokens', 0) + last.get('cache_read_input_tokens', 0) + last.get('cache_creation_input_tokens', 0), model

def first_words(path):
    with open(path, errors='replace') as f:
        for raw in f:
            try: o = json.loads(raw)
            except Exception: continue
            if o.get('type') != 'user': continue
            c = (o.get('message') or {}).get('content')
            t = c if isinstance(c, str) else ' '.join(b.get('text', '') for b in c or [] if isinstance(b, dict))
            t = ' '.join(t.replace('<pasted_content', ' ').split())
            if t: return t[:70]
    return ''

if __name__ == '__main__':
    files = sys.argv[1:] or sorted(glob.glob(os.path.join(PROJ, '*.jsonl')), key=os.path.getmtime, reverse=True)[:6]
    for p in files:
        p = p if os.path.exists(p) else os.path.join(PROJ, p)
        n, model = context_tokens(p)
        pct = 100.0 * n / LIMIT
        flag = '  HANDOFF DUE' if pct >= HANDOFF else ''
        print('%s  %-18s %8d tok  %5.1f%%%s  | %s' % (os.path.basename(p)[:8], model or '-', n, pct, flag, first_words(p)))

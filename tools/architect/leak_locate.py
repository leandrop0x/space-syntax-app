# Locate where a secret value appears in a session transcript WITHOUT ever printing it.
import json, os, re, sys
kp = os.path.expanduser('~/keys/spacesyntaxapp/key.properties')
secrets = set()
for ln in open(kp):
    m = re.match(r'^(storePassword|keyPassword)=(.*)$', ln.rstrip('\n'))
    if m and m.group(2): secrets.add(m.group(2))
def red(s):
    for x in secrets: s = s.replace(x, '[REDACTED-SECRET]')
    return s
path = sys.argv[1]
uses = {}
hits = []
with open(path, errors='replace') as f:
    for i, raw in enumerate(f, 1):
        try: o = json.loads(raw)
        except Exception: continue
        msg = o.get('message') or {}
        content = msg.get('content')
        if isinstance(content, list):
            for c in content:
                if isinstance(c, dict) and c.get('type') == 'tool_use':
                    uses[c.get('id')] = (i, c.get('name'), json.dumps(c.get('input'))[:700])
        if any(x in raw for x in secrets):
            hits.append((i, o))
print('file:', os.path.basename(path), '| hits:', len(hits))
for i, o in hits:
    msg = o.get('message') or {}
    print('--- line', i, '| type:', o.get('type'), '| role:', msg.get('role'), '| ts:', o.get('timestamp'), '| sessionId:', o.get('sessionId'))
    content = msg.get('content')
    if isinstance(content, str):
        idx = min(content.find(x) for x in secrets if x in content)
        print('  text around hit:', red(content[max(0, idx-300): idx+120]).replace('\n', ' ⏎ '))
    elif isinstance(content, list):
        for c in content:
            if not isinstance(c, dict): continue
            blob = json.dumps(c)
            if any(x in blob for x in secrets):
                print('  block type:', c.get('type'), '| tool_use_id:', c.get('tool_use_id'), '| name:', c.get('name'))
                if c.get('type') == 'tool_result' and c.get('tool_use_id') in uses:
                    li, nm, inp = uses[c['tool_use_id']]
                    print('  produced by tool_use at line', li, ':', nm, red(inp))
                if c.get('type') == 'tool_use':
                    print('  tool input:', red(json.dumps(c.get('input'))[:900]))
                txt = red(blob)
                j = txt.find('[REDACTED-SECRET]')
                print('  redacted context:', txt[max(0, j-400): j+160].replace('\\n', ' ⏎ '))
    else:
        txt = red(raw); j = txt.find('[REDACTED-SECRET]')
        print('  redacted raw context:', txt[max(0, j-400): j+160])

#!/usr/bin/env python3
"""Extract inline Python from shell scripts for repo-py3-check.py.

    repo-py3-inline.py SCRIPTS_LIST OUT_DIR    writes OUT_DIR/sNNN.py and OUT_DIR/index.json
    repo-py3-check.py <(ls OUT_DIR/s*.py) result.json

Finds `python3 ... <<EOF` heredocs and `python3 -c '...'`/`"..."` arguments.
A snippet inside a double-quoted shell string is read raw: a syntax flag there
may be shell escaping, not Python — confirm by letting bash expand the command
(InsightSetup, script rules at the top).
"""
import re, sys, os, json
out = sys.argv[2]; n = 0; index = []
for f in open(sys.argv[1]).read().split():
    src = open(f, encoding='utf-8', errors='replace').read()
    snippets = []
    # heredocs fed to python3:  python3 [args] - <<'EOF' ... EOF  (also <<EOF, <<-EOF)
    for m in re.finditer(r"python3?[^\n]*<<-?\s*(['\"]?)(\w+)\1[^\n]*\n(.*?)\n\s*\2\s*$", src, re.S | re.M):
        snippets.append((src[:m.start()].count('\n') + 1, m.group(3), 'heredoc'))
    # python3 -c '...'  and  python3 -c "..."
    for m in re.finditer(r"python3?(?:\s+-I)?\s+-c\s+(['\"])(.*?)(?<!\\)\1", src, re.S):
        body = m.group(2)
        if m.group(1) == '"':
            body = body.replace('\\"', '"').replace('\\$', '$').replace('\\\\', '\\')
        snippets.append((src[:m.start()].count('\n') + 1, body, '-c'))
    for line, body, kind in snippets:
        n += 1
        p = os.path.join(out, 's%03d.py' % n)
        open(p, 'w').write(body + '\n')
        index.append({'file': f, 'line': line, 'kind': kind, 'snippet': p})
json.dump(index, open(os.path.join(out, 'index.json'), 'w'))
print(n, 'snippets from', len(set(i['file'] for i in index)), 'scripts')

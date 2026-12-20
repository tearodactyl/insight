#!/usr/bin/env python3
"""Compare the repository's samples and reference copies with the files on a host.

The repository is definitive (InsightSetup, "Samples and reference copies"); each
host file is normalized toward the sample's form, then compared:

  bytes     reference copies of package files: must be identical
  lines     units and scripts: '##' lines and blank lines are dropped, then line by line
  keyvalue  zero.conf, journald drop-ins: comments dropped, key=value pairs compared
  json      bitcore-node.json: parsed; the '_comment' key is dropped
  nginx     comments dropped, directives compared; on the host only the top-level
            directives and the server blocks for the sample's names are taken

Credentials (rpcuser, rpcpassword, rpcauth) compare as <REDACTED> on both sides.

Map files, read in order; a later 'file' line for the same sample replaces the earlier:
  file   <format> <sample, relative to the repository> <host path>
  name   <host name> <placeholder>              host names, mapped to the sample's
  expect <sample> <what> <reason ...>           a known deviation, reported, not drift
         <what> is a JSON key path (a.b.c), a normalized line in double quotes, or *
         for the whole file (the only form for bytes); the reason is free text

Usage: insight-config-check.py MAP [MAP ...]
Exit: 0 match (known deviations allowed), 1 drift, 2 a file is missing or unreadable.
Python 3.6 or later; read-only.
"""
import difflib
import io
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SECRET_KEYS = ('rpcuser', 'rpcpassword', 'rpcauth')
MASK = '<REDACTED>'
# expect <sample> <what, or "a line with spaces"> <reason, free text>
EXPECT = re.compile(r'^expect\s+(\S+)\s+(?:"([^"]*)"|(\S+))\s+(.+)$')


def read_maps(paths):
    files, names, expects = {}, [], {}
    for path in paths:
        for n, raw in enumerate(io.open(path, encoding='utf-8'), 1):
            line = raw.strip()
            if not line or line.startswith('#'):
                continue
            m = EXPECT.match(line)
            f = line.split()
            if m:
                what = m.group(3) if m.group(3) is not None else m.group(2)
                expects.setdefault(m.group(1), []).append((what, m.group(4)))
            elif f[0] == 'file' and len(f) == 4:
                files[f[2]] = (f[1], os.path.expanduser(f[3]))
            elif f[0] == 'name' and len(f) == 3:
                names.append((f[1], f[2]))
            else:
                sys.exit('%s:%d: cannot read: %s' % (path, n, line))
    names.sort(key=lambda p: -len(p[0]))
    return files, names, expects


def apply_names(text, names):
    for real, placeholder in names:
        text = text.replace(real, placeholder)
    return text


def mask_line(line):
    m = re.match(r'\s*(%s)\s*=' % '|'.join(SECRET_KEYS), line)
    return '%s=%s' % (m.group(1), MASK) if m else line


def norm_lines(text):
    out = []
    for line in text.splitlines():
        line = line.rstrip()
        if line and not line.lstrip().startswith('##'):
            out.append(mask_line(line))
    return out


def norm_keyvalue(text):
    out = []
    for line in text.splitlines():
        line = line.strip()
        if line and not line.startswith(('#', ';')):
            out.append(mask_line(re.sub(r'\s*=\s*', '=', line, count=1)))
    return out


def norm_json(text):
    def walk(node, path):
        if isinstance(node, dict):
            for k in sorted(node):
                if k == '_comment':
                    continue
                v = MASK if k in SECRET_KEYS else node[k]
                for item in walk(v, path + [k]):
                    yield item
        elif isinstance(node, list):
            for i, v in enumerate(node):
                for item in walk(v, path + [str(i)]):
                    yield item
        else:
            yield '.'.join(path), json.dumps(node)
    return ['%s = %s' % kv for kv in walk(json.loads(text), [])]


def nginx_parse(text):
    """Return a list of (tokens, children); children is None for a plain directive."""
    root, stack, tokens, tok, quote, i = [], [], [], '', None, 0
    cur = root
    while i < len(text):
        c = text[i]
        if quote:
            tok += c
            if c == '\\' and i + 1 < len(text):
                tok += text[i + 1]
                i += 1
            elif c == quote:
                quote = None
        elif c in '"\'':
            quote = c
            tok += c
        elif c == '#':
            while i < len(text) and text[i] != '\n':
                i += 1
            continue
        elif c.isspace() or c in ';{}':
            if tok:
                tokens.append(tok)
                tok = ''
            if c == ';':
                cur.append((tokens, None))
                tokens = []
            elif c == '{':
                block = (tokens, [])
                cur.append(block)
                stack.append(cur)
                cur, tokens = block[1], []
            elif c == '}':
                cur = stack.pop()
        else:
            tok += c
        i += 1
    return root


def server_names(block):
    return set(t for toks, kids in block[1] if kids is None and toks[:1] == ['server_name']
               for t in toks[1:])


def nginx_render(items, depth=0):
    out = []
    for toks, kids in items:
        if kids is None:
            out.append('  ' * depth + ' '.join(toks) + ';')
        else:
            out.append('  ' * depth + ' '.join(toks) + ' {')
            out.extend(nginx_render(kids, depth + 1))
            out.append('  ' * depth + '}')
    return out


def norm_nginx(text, keep_names=None):
    items = nginx_parse(text)
    if keep_names is not None:
        items = [b for b in items if b[1] is None or server_names(b) & keep_names]
    return nginx_render(items)


def load(path):
    with io.open(path, encoding='utf-8', errors='replace') as f:
        return f.read()


def check(sample, fmt, host_path, names, expects):
    spath = os.path.join(REPO, sample)
    try:
        if fmt == 'bytes':
            with open(spath, 'rb') as a, open(host_path, 'rb') as b:
                same = a.read() == b.read()
            if same:
                return 'ok', [], 0
            reasons = [r for what, r in expects.get(sample, []) if what == '*']
            if reasons:
                return 'ok, known deviation', ['  known: ' + r for r in reasons], 0
            return 'DRIFT', ['  bytes differ'], 1
        s_text, h_text = load(spath), apply_names(load(host_path), names)
    except (IOError, OSError) as e:
        return 'MISSING', ['  %s' % e], 2
    if fmt == 'lines':
        s, h = norm_lines(s_text), norm_lines(h_text)
    elif fmt == 'keyvalue':
        s, h = norm_keyvalue(s_text), norm_keyvalue(h_text)
    elif fmt == 'json':
        s, h = norm_json(s_text), norm_json(h_text)
    elif fmt == 'nginx':
        keep = set()
        for b in nginx_parse(s_text):
            if b[1] is not None:
                keep |= server_names(b)
        s, h = norm_nginx(s_text), norm_nginx(h_text, keep)
    else:
        return 'MISSING', ['  unknown format %s' % fmt], 2
    diff = [d for d in difflib.unified_diff(s, h, 'sample', 'host', n=0, lineterm='')
            if not d.startswith(('---', '+++', '@@'))]
    known = expects.get(sample, [])
    if any(what == '*' for what, _ in known):
        reasons = [r for what, r in known if what == '*']
        return ('ok, known deviation' if diff else 'ok'), ['  known: ' + r for r in reasons] if diff else [], 0
    rest, notes = [], set()
    for d in diff:
        body = d[1:]
        hit = [(w, r) for w, r in known if body == w or body.startswith(w + ' = ')
               or body.startswith(w + '.')]
        if hit:
            notes.add('  known: %s (%s)' % hit[0])
        else:
            rest.append('  ' + d)
    status = 'DRIFT' if rest else ('ok, known deviation' if notes else 'ok')
    return status, sorted(notes) + rest, 1 if rest else 0


def main(argv):
    if len(argv) < 2 or argv[1] in ('-h', '--help'):
        print(__doc__)
        return 0 if len(argv) > 1 else 2
    files, names, expects = read_maps(argv[1:])
    worst = 0
    for sample in sorted(files):
        fmt, host_path = files[sample]
        status, lines, code = check(sample, fmt, host_path, names, expects)
        print('%-60s %s' % (sample, status))
        for line in lines:
            print(line)
        worst = max(worst, code)
    return worst


if __name__ == '__main__':
    sys.exit(main(sys.argv))

#!/usr/bin/env python3
"""Python 3 compatibility check for scripts and trees.

    repo-py3-check.py LIST OUT.json      LIST: one file path per line

Compiles every file with the running interpreter (run it with each target: the
oldest host's python3 and the newest, e.g. 3.6 and 3.10/3.12) and counts Python 2
patterns and modules removed in 3.12. Prints the number of flagged files; details
go to OUT.json. A syntax entry means the file cannot run on that interpreter.
Pattern hits are signals, not proof: guarded fallback imports, comments and strings
also match. 'needs' estimates the minimum Python from library calls and syntax that
compile everywhere but fail at run time on older versions (e.g. `X | None`).
"""
import sys, re, json
pat = {
 'print_stmt': r'^\s*print\s+[^\s(=]',
 'except_comma': r'^\s*except\s+[\w.]+\s*,\s*\w+\s*:',
 'py2_modules': r'^\s*(import|from)\s+(urllib2|urlparse|ConfigParser|StringIO|cStringIO|cPickle|commands|httplib|HTMLParser|Queue|SocketServer|BaseHTTPServer|SimpleHTTPServer|xmlrpclib|__builtin__|exceptions|sets|md5|sha)\b',
 'py2_builtins': r'\b(unicode|basestring|xrange|raw_input|execfile|reduce|long|unichr)\s*\(|\.has_key\(|\.iteritems\(|\.itervalues\(|\.iterkeys\(',
 'removed_3_12': r'^\s*(import|from)\s+(imp|distutils|asynchat|asyncore|smtpd)\b',
 'env_python_shebang': r'\A#!\s*/usr/bin/env\s+python\s*$|\A#!\s*/usr/bin/python\s*$|\A#!\s*/usr/bin/python2',
}
api = [
 ('3.7', r'\btext\s*=\s*True|\bcapture_output\s*=|\.fromisoformat\(|\basyncio\.run\(|\bimportlib\.resources\b|from __future__ import annotations|\bdataclasses\b'),
 ('3.8', r'\bshlex\.join\(|\bmath\.(prod|isqrt|dist)\(|\bfunctools\.cached_property\b|\bimportlib\.metadata\b'),
 ('3.9', r'\.removeprefix\(|\.removesuffix\(|\bzoneinfo\b|\b(list|dict|tuple|set)\[[A-Za-z]|\bgraphlib\b'),
 ('3.10', r'^\s*match\s+\S.*:\s*$|\b\w+\s*\|\s*None\b|\bzip\([^)]*strict\s*='),
 ('3.11', r'\btomllib\b|\bExceptionGroup\b|\bexcept\*'),
]
res = {}
for f in open(sys.argv[1]).read().split('\n'):
    if not f: continue
    try: src = open(f, 'rb').read()
    except Exception as e: res[f] = {'unreadable': 1}; continue
    r = {}
    try: compile(src, f, 'exec')
    except SyntaxError as e: r['syntax'] = '%s:%s' % (e.lineno, (e.msg or '')[:40])
    except Exception as e: r['syntax'] = type(e).__name__
    txt = src.decode('utf-8', 'replace')
    for k, p in pat.items():
        n = len(re.findall(p, txt, re.M))
        if n: r[k] = n
    need = [v for v, p in api if re.search(p, txt, re.M)]
    # the walrus is syntax: ask the parser, since `(?:=` inside a regex string is not one
    if 'syntax' not in r and sys.version_info >= (3, 8):
        import ast
        if any(isinstance(n, ast.NamedExpr) for n in ast.walk(ast.parse(src))):
            need.append('3.8')
    if need: r['needs'] = max(need, key=lambda x: tuple(map(int, x.split('.'))))
    if r: res[f] = r
json.dump(res, open(sys.argv[2], 'w'))
print(len(res), 'files flagged by', sys.version.split()[0])

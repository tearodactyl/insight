#!/usr/bin/env python3
"""Inventory the scripts of one or more directories.

    repo-script-inventory.py DIR [DIR ...]

For each directory (a git checkout: tracked files only; otherwise every file,
skipping node_modules and .git) counts shell and Python scripts, their lines and
bytes, and the Python embedded in shell scripts (`python3 -c '...'` arguments and
`python3 ... <<EOF` heredocs): snippets, lines, and the longest one. A long inline
snippet is the usual sign that code belongs in its own .py file (InsightSetup,
"Python inside shell scripts").

A file is a shell script if it ends in .sh or starts with a sh/bash shebang; a
Python script if it ends in .py or starts with a python shebang. Python 3.6+.
"""
import os
import re
import subprocess
import sys

HEREDOC = re.compile(r"python3?[^\n]*<<-?\s*(['\"]?)(\w+)\1[^\n]*\n(.*?)\n\s*\2\s*$", re.S | re.M)
DASHC = re.compile(r"python3?(?:\s+-I)?\s+-c\s+(['\"])(.*?)(?<!\\)\1", re.S)
SKIP = {"node_modules", ".git"}


def listing(root):
    if os.path.isdir(os.path.join(root, ".git")):
        out = subprocess.run(["git", "-C", root, "ls-files", "-z"], stdout=subprocess.PIPE, check=True).stdout
        return [os.path.join(root, f) for f in out.decode().split("\0") if f]
    found = []
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if x not in SKIP]
        found += [os.path.join(d, f) for f in files]
    return found


def kind(path):
    try:
        with open(path, "rb") as f:
            first = f.readline(200).decode("utf-8", "replace")
    except OSError:
        return None
    if path.endswith(".py") or (first.startswith("#!") and "python" in first):
        return "python"
    if path.endswith(".sh") or (first.startswith("#!") and re.search(r"\b(ba)?sh\b", first)):
        return "shell"
    return None


def main(dirs):
    if not dirs:
        sys.exit(__doc__)
    print("%-30s %-7s %5s %7s %8s %6s %6s %7s" % ("directory", "lang", "files", "lines", "bytes", "snips", "lines", "longest"))
    for root in dirs:
        agg = {}
        for p in listing(root):
            k = kind(p)
            if not k:
                continue
            src = open(p, encoding="utf-8", errors="replace").read()
            a = agg.setdefault(k, [0, 0, 0, 0, 0, 0])
            a[0] += 1
            a[1] += src.count("\n")
            a[2] += len(src.encode())
            if k == "shell":
                bodies = [m.group(3) for m in HEREDOC.finditer(src)] + [m.group(2) for m in DASHC.finditer(src)]
                for b in bodies:
                    n = b.count("\n") + 1
                    a[3] += 1
                    a[4] += n
                    a[5] = max(a[5], n)
        name = os.path.basename(os.path.abspath(root))
        for k in sorted(agg):
            a = agg[k]
            extra = (a[3], a[4], a[5]) if k == "shell" else ("", "", "")
            print("%-30s %-7s %5d %7d %8d %6s %6s %7s" % ((name, k) + tuple(a[:3]) + extra))


if __name__ == "__main__":
    main(sys.argv[1:])

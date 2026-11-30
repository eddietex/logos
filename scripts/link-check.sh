#!/usr/bin/env bash
# Check every wikilink in the wiki for the two failures that reading the page will not catch.
#
#   scripts/link-check.sh          # check wiki/
#   scripts/link-check.sh -a       # also list the expected unstarted-book baseline
#   scripts/link-check.sh -a docs  # check a different vault root
#
# Check 1 — wrapped links: a `[[` and its `]]` on different lines. Obsidian only parses a link
# that sits entirely on one line, so a link broken by the ~100-column wrap is not a broken link,
# it is not a link at all — it renders as literal text and vanishes from the graph and from
# backlinks. Nothing that searches for `[[...]]` can see it, which is why check 2 cannot replace
# this one. Any finding is a bug.
#
# Check 2 — dangling targets: links whose page does not exist. A target resolves if either
# Obsidian link form resolves: a path-style link from the vault root (`[[books/index]]`) or the
# ordinary shortest-path link (`[[David]]`). Book pages that are linked from books/index.md but
# not yet written are the expected baseline (one per not-yet-started book) and are counted, not
# reported.
#
# Both checks skip fenced code blocks and inline code spans, because wiki/log.md quotes broken
# links verbatim whenever it records a link problem, and those examples must not register as
# findings.
#
# Exits 0 when clean, 1 when either check finds something real.

set -euo pipefail

SHOW_BASELINE=0
if [[ "${1:-}" == "-a" ]]; then
  SHOW_BASELINE=1
  shift
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
DIR="${1:-wiki}"

if [[ ! -d "$DIR" ]]; then
  echo "no such directory: $DIR" >&2
  exit 1
fi

exec python3 - "$DIR" "$SHOW_BASELINE" <<'PY'
import os
import re
import sys

dir_arg = sys.argv[1].rstrip("/") or "."
show_baseline = sys.argv[2] == "1"

md_files = []
for root, dirs, files in os.walk(dir_arg):
    dirs.sort()
    for name in sorted(files):
        if name.endswith(".md"):
            full = os.path.join(root, name)
            rel_from_dir = os.path.relpath(full, dir_arg).replace(os.sep, "/")
            display_path = (dir_arg + "/" + rel_from_dir) if dir_arg != "." else rel_from_dir
            md_files.append((full, rel_from_dir, display_path))

by_path = set()
by_name = set()
for _, rel, _ in md_files:
    no_ext = rel[:-3]
    by_path.add(no_ext)
    by_name.add(no_ext.rsplit("/", 1)[-1])

fence_re = re.compile(r"^[ \t]*```")
inline_code_re = re.compile(r"`[^`]*`")
wikilink_re = re.compile(r"\[\[[^]]*\]\]")

wrapped = []
sources = {}

for full, _, display_path in md_files:
    fence = False
    with open(full, "r", encoding="utf-8", errors="replace") as fh:
        for lineno, raw_line in enumerate(fh, 1):
            line = raw_line.rstrip("\r\n")
            if fence_re.match(line):
                fence = not fence
                continue
            if fence:
                continue
            cleaned = inline_code_re.sub("", line)
            if cleaned.count("[[") != cleaned.count("]]"):
                wrapped.append(f"{display_path}:{lineno}")
            for match in wikilink_re.finditer(cleaned):
                target = match.group(0)[2:-2]
                target = target.split("|", 1)[0]
                target = target.split("#", 1)[0]
                target = target.strip(" \t")
                if not target or target in by_path or target in by_name:
                    continue
                sources.setdefault(target, set()).add(display_path)

status = 0

if wrapped:
    print("WRAPPED LINKS — a [[ and its ]] on different lines, so Obsidian sees no link at all:")
    for hit in wrapped:
        print(f"  {hit}")
    print()
    status = 1

books_index = f"{dir_arg}/books/index.md" if dir_arg != "." else "books/index.md"
baseline = []
unexpected = []
for tgt, srcs in sources.items():
    if books_index in srcs:
        baseline.append(tgt)
    else:
        unexpected.append(tgt)

if unexpected:
    print("DANGLING LINKS — target page does not exist:")
    for tgt in sorted(unexpected):
        linked_from = ", ".join(sorted(sources[tgt]))
        print(f"  {tgt}\n      linked from: {linked_from}")
    print()
    status = 1

if baseline:
    if show_baseline:
        print(f"Not-yet-started book pages (expected baseline, {len(baseline)}):")
        for tgt in sorted(baseline):
            print(f"  {tgt}")
        print()
    else:
        print(f"Not-yet-started book pages (expected baseline): {len(baseline)}  — pass -a to list them")
        print()

if status == 0:
    print("link checks clean")

sys.exit(status)
PY

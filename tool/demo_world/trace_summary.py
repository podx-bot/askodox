"""Which of OUR code lines a server error went through (demo world, 2026-12-22).

The plain error count said only "database is locked"; this keeps, per error, the app's own frames (newest last) so the
next report shows where the lock was waited for.
  python tool/demo_world/trace_summary.py server.log > server_traces.txt
"""
from __future__ import annotations

import collections
import re
import sys

FRAME = re.compile(r'File "[^"]*/backend/(app/[^"]+)", line (\d+), in (\S+)')


def summary(lines):
    counts: collections.Counter = collections.Counter()
    frames, inside = [], False
    for line in lines:
        if "Traceback (most recent call last)" in line:
            inside, frames = True, []
            continue
        if not inside:
            continue
        m = FRAME.search(line)
        if m:
            frames.append(f"{m.group(1)}:{m.group(2)} {m.group(3)}")
            continue
        text = line.strip().lstrip("| ").strip()
        if re.match(r"^[A-Za-z0-9_.]+(Error|Exception)\b", text):
            counts[(text[:120], tuple(frames[-4:]))] += 1
            inside = False
    return counts


def main() -> None:
    with open(sys.argv[1], errors="replace") as fh:
        lines = fh.readlines()
    counts = summary(lines)
    holders = collections.Counter(l.split("by one of: ", 1)[-1].strip()[:900] for l in lines
                                  if "ASKODOX LOCK WATCH" in l)
    for text, n in holders.most_common(15):
        print(f"{n:5d}  LOCK HELD LONG by one of: {text}")
    for (error, frames), n in counts.most_common(40):
        print(f"{n:5d}  {error}")
        for f in frames:
            print(f"         {f}")


if __name__ == "__main__":
    main()

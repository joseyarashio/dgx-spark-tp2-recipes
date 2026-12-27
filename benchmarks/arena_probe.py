#!/usr/bin/env python3
"""glibc arena view of a rank process (run with sudo). usage: arena_probe.py PATTERN
Prints one JSON line: main [heap] RSS, count and RSS of non-main arena heaps, MALLOC_* env.
A non-main glibc arena heap is an anonymous mapping that starts on a 64 MiB boundary (HEAP_MAX_SIZE), whose rw-p
head may be followed by contiguous ---p reserve, total span <= 64 MiB. MALLOC_ARENA_MAX=N caps main + non-main at N.
The main heap ([heap], brk) is not capped by MALLOC_ARENA_MAX."""
import json, re, subprocess, sys

M = 1 << 20
HM = 64 * M
pid = subprocess.run(["pgrep", "-f", sys.argv[1]], capture_output=True, text=True).stdout.split()[0]
rows, cur = [], None
for line in open(f"/proc/{pid}/smaps"):
    m = re.match(r"^([0-9a-f]+)-([0-9a-f]+) (\S+) \S+ \S+ (\d+)\s*(.*)$", line)
    if m:
        cur = [int(m[1], 16), int(m[2], 16), m[3], m[4], m[5].strip(), 0]
        rows.append(cur)
    elif line.startswith("Rss:") and cur:
        cur[5] = int(line.split()[1]) * 1024
heap = sum(r[5] for r in rows if r[4] == "[heap]")
n = rss = 0
for i, r in enumerate(rows):
    if r[3] == "0" and r[4] == "" and r[0] % HM == 0 and r[2] == "rw-p":
        span, j = r[1] - r[0], i + 1
        while j < len(rows) and rows[j][0] == rows[j - 1][1] and rows[j][2] == "---p" and rows[j][3] == "0" and rows[j][4] == "":
            span += rows[j][1] - rows[j][0]
            j += 1
        if span <= HM:
            n += 1
            rss += r[5]
env = sorted(e.decode() for e in open(f"/proc/{pid}/environ", "rb").read().split(b"\0") if e.startswith(b"MALLOC_"))
th = int(re.search(r"Threads:\s+(\d+)", open(f"/proc/{pid}/status").read()).group(1))
print(json.dumps({"pid": int(pid), "threads": th, "heap_mib": round(heap / M, 1), "arenas": n, "arena_rss_mib": round(rss / M, 1), "env": env}))

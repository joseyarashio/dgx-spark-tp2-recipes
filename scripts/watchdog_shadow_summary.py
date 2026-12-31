#!/usr/bin/env python3
"""Summarize the watchdog 2c shadow log (observe-only). Coverage first, alarms second.

Usage: shadow_summary.py [LOG] [--since 'YYYY-MM-DD HH:MM:SS']
Counts each run's outcome (idle runs are not logged; journalctl gives the run count). A quiet log is only
meaningful if busy evaluations happened.
Exit 0 always; prints a verdict line: CLEAN / ATTENTION (would-heal, anomaly, degraded or config errors present)
/ INSUFFICIENT (too few busy evaluations to judge).
"""
import re, sys, collections, datetime

LOG = "/home/joseyarashio/.cache/dsv41-1214-logs/watchdog_shadow.log"
args = sys.argv[1:]
since = None
if "--since" in args:
    i = args.index("--since"); since = args[i + 1]; del args[i:i + 2]
if args: LOG = args[0]

pat = re.compile(r"^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\] \[WATCHDOG\] (.*)$")
cls = collections.Counter(); alarms = []; first = last = None; rail_moves = []
for line in open(LOG, errors="replace"):
    m = pat.match(line.rstrip("\n"))
    if not m: continue
    ts, msg = m.groups()
    if since and ts < since: continue
    first = first or ts; last = ts
    if not msg.startswith("2c: "):
        cls["other"] += 1; alarms.append(line.strip()); continue
    body = msg[4:]
    if body.startswith("idle"): cls["idle"] += 1
    elif body.startswith("rails moved"):
        cls["busy: rails moved"] += 1
        s = re.search(r"after (\d+)s", body); rail_moves.append(int(s.group(1)) if s else 0)
    elif body.startswith("engine counters moved"): cls["busy: engine moved, rails flat"] += 1
    elif body.startswith("drained"): cls["busy: drained"] += 1
    elif body.startswith("start-dsv41.sh"): cls["skip: restart running"] += 1
    elif body.startswith("WOULD HEAL"): cls["WOULD HEAL"] += 1; alarms.append(line.strip())
    elif body.startswith("anomaly"): cls["ANOMALY (probe answered)"] += 1; alarms.append(line.strip())
    elif body.startswith("coverage degraded"): cls["DEGRADED"] += 1; alarms.append(line.strip())
    else: cls["CONFIG/OTHER"] += 1; alarms.append(line.strip())

busy = sum(v for k, v in cls.items() if k.startswith("busy"))
total = sum(cls.values())
print(f"window {first} -> {last}; runs {total}; busy evaluations {busy}")
for k, v in sorted(cls.items(), key=lambda kv: -kv[1]):
    print(f"  {v:6d}  {k}")
if rail_moves:
    rail_moves.sort()
    print(f"  rails-moved exit step: max {rail_moves[-1]}s, p99 {rail_moves[int(len(rail_moves)*0.99)-1 if len(rail_moves)>1 else 0]}s")
for a in alarms[:20]: print("  !", a[:240])
bad = cls["WOULD HEAL"] + cls["ANOMALY (probe answered)"] + cls["DEGRADED"] + cls["CONFIG/OTHER"] + cls["other"]
verdict = "ATTENTION" if bad else ("INSUFFICIENT" if busy < 500 else "CLEAN")
print(f"VERDICT {verdict} (bad lines {bad}; need >= 500 busy evaluations for CLEAN)")

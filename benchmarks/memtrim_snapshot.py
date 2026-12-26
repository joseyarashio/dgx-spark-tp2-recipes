#!/usr/bin/env python3
"""Idle memory snapshot of this node + its rank process (run with sudo). usage: memtrim_snapshot.py PATTERN
Prints one JSON line: MemAvailable/Shmem/AnonPages (GiB) and the rank's RssAnon/RssShmem/heap/zero-map RSS (GiB)."""
import json, re, subprocess, sys

pat = sys.argv[1]
mi = {}
for line in open("/proc/meminfo"):
    k, _, v = line.partition(":")
    if k in ("MemAvailable", "MemFree", "Shmem", "AnonPages", "Cached", "SwapTotal", "SwapFree", "Slab", "SUnreclaim", "PageTables"):
        mi[k] = int(v.split()[0]) / 1048576
out = {"MemAvailable": round(mi["MemAvailable"], 3), "Shmem": round(mi["Shmem"], 3), "AnonPages": round(mi["AnonPages"], 3),
       "Cached": round(mi["Cached"], 3), "SwapUsed": round(mi["SwapTotal"] - mi["SwapFree"], 3),
       "Slab": round(mi["Slab"], 3), "SUnreclaim": round(mi["SUnreclaim"], 3), "PageTables": round(mi["PageTables"], 3)}
try:  # RDMA resources per HCA (qp/mr/cq): NCCL's IB connections show up here
    rr = subprocess.run(["rdma", "resource", "show"], capture_output=True, text=True, timeout=5).stdout
    out["rdma"] = {m.group(1): {k: int(v) for k, v in re.findall(r"(qp|mr|cq) (\d+)", m.group(2))}
                   for m in re.finditer(r"\d+: (\S+): (.*)", rr)}
except Exception:
    out["rdma"] = None
pids = subprocess.run(["pgrep", "-f", pat], capture_output=True, text=True).stdout.split()
if pids:
    pid = pids[0]
    st = open(f"/proc/{pid}/status").read()
    for f in ("VmRSS", "RssAnon", "RssShmem"):
        m = re.search(rf"{f}:\s+(\d+)", st)
        out[f] = round(int(m.group(1)) / 1048576, 3) if m else None
    heap = zero = 0
    cur = None
    zmaps = 0
    for line in open(f"/proc/{pid}/smaps"):
        if re.match(r"^[0-9a-f]+-[0-9a-f]+ ", line):
            parts = line.split(None, 5)
            name = parts[5].strip() if len(parts) > 5 else ""
            cur = "heap" if name == "[heap]" else ("zero" if "/zero" in name else None)
            zmaps += cur == "zero"
        elif line.startswith("Rss:") and cur:
            kb = int(line.split()[1])
            if cur == "heap":
                heap += kb
            else:
                zero += kb
    out.update({"heap": round(heap / 1048576, 3), "zero_rss": round(zero / 1048576, 3), "zero_maps": zmaps})
    env = open(f"/proc/{pid}/environ", "rb").read().split(b"\0")
    out["env"] = sorted(e.decode() for e in env if e.startswith((b"NCCL_MAX_NCHANNELS", b"NCCL_BUFFSIZE", b"NCCL_PROTO", b"MALLOC_")))
print(json.dumps(out))

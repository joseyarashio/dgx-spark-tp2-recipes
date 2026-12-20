# Operator position (challenge it)
B1. Root cause of the no-tools raw-DSML leaks and of cross-request context contamination is the Imprint recall placement bug (recalled state imported at a placeholder extent 0 over another kept state). Evidence: deterministic repro RED->GREEN; leak replay 9/180 -> 0/180 under tools traffic; S4 leaks 0 across 4 p23 runs vs 1-18 on p22/x3gm.
B2. The bug predates x3gm (p8-nvme), so p20 production served contaminated contexts too; the fix is binary-independent and should go upstream.
B3. Memory: the fix does not cost memory (ABBA NO_BINARY_EFFECT). The 08:50 ABORT was system state (no restart, rank0 swap residue, concurrent agent/browser/cron work). Clean run passes with min 3.006 GiB, swap +56.6 MiB (both near the 3.0 GiB / 64 MiB gates).
B4. Release p23-recallfix: tag v2b2-p23-recallfix, update README/report, submit fix upstream. Keep x3gm (cold prefill ~9-13% faster, decode no effect).
B5. Follow-ups, not blockers: memory headroom is thin under the 1 h scenario (gates nearly touched; Imprint learn writes cause 1 s dips); clock share 92% (<95% marathon gate); P0 p50 1.35 s vs 0.61 s in run 1 unexplained.


# Dossier: p23-recallfix release (2026-12-20)

## Root cause and fix
- Bug: families/dsv41/lanes.zig NVMe Imprint recall. snapReadFn built the recalled Snap with base=0 placeholder; fillOpen resumed it 'in place' at extent 0 and importExtent'ed its compressed-KV rows over whatever kept state lived there; rank 1 snap_load imported at the placeholder base immediately. Present since commit 262249bf38 (p8-nvme): p20 and p22-x3gm both affected.
- Symptom: a warm prompt restored another request's compressed context; the model could not see its code and emitted raw DSML tool calls (ls/find/read_file) in no-tools replies; deterministic warm-vs-cold fingerprint answered with another corpus's values.
- Fix commit 5ac7943105 (branch p23-recallfix on TensorFold-p20 = p21-x3gm + fix). Built out.p23recallfix with x3gm fatbins, TF_DS_X3GM=1 unchanged.

## Fix diff
```diff
commit 5ac7943105c2808331b2f8fc21308bb16d415af9
Author: Johnny Lee <6802342+joseyarashio@users.noreply.github.com>
Date:   Sun Dec 20 02:04:07 2026 +0800

    dsv41 lanes: a prompt state read back from disk is placed in a free extent (rank 0 placed it at base 0 and imported its compressed rows over another kept state's; rank 1 imported at the placeholder base on snap_load). Rank 1 stages the rows until snap_restore names the extent; staged states hold no pool rows in placement/staleness; unit test

diff --git a/zig/src/families/dsv41/lanes.zig b/zig/src/families/dsv41/lanes.zig
index 7e41a4aaba..bcbfe59028 100644
--- a/zig/src/families/dsv41/lanes.zig
+++ b/zig/src/families/dsv41/lanes.zig
@@ -570,12 +570,15 @@ pub const Lanes = struct {
                 // in place unless the extent runs past the pool, a live stream holds it, or another kept state has
                 // rows past the kept ones (resuming there would stale it: the rows go to a free extent instead, as
                 // the Python lane's _place resumes "here" only in a free extent)
-                moved = sn.base + size > m.pool_cap or clashes(taken[0..nt], sn.base, sn.base + size) or self.keptOver(sn.base + sn.at, sn.base + size, sn);
+                // a state read back from disk (staged) holds no rows in the pool yet: it always takes a free extent,
+                // never base 0 by default (importing there wrote over another kept state's rows)
+                moved = sn.staged_b != null or sn.base + size > m.pool_cap or clashes(taken[0..nt], sn.base, sn.base + size) or self.keptOver(sn.base + sn.at, sn.base + size, sn);
             } else s.reuse_failed = true;
         }
-        const base = if (kept != null and !moved) kept.?.base else try self.placeKept(taken[0..nt], size, kept);
+        const source: ?*Snap = if (kept) |sn| (if (sn.staged_b != null) null else sn) else null;
+        const base = if (kept != null and !moved) kept.?.base else try self.placeKept(taken[0..nt], size, source);
         // placeKept may grow the source in place when a separate copy cannot fit.
-        if (kept) |sn| moved = base != sn.base;
+        if (kept) |sn| moved = sn.staged_b != null or base != sn.base;
         if (s.cut_in > 0) {
             const resume_at: usize = if (kept) |sn| (if (moved and sn.stale) 0 else sn.at) else 0;
             if (len - resume_at > s.cut_in or lanes.Engine.picturesPast(s.images, resume_at)) {
@@ -674,6 +677,7 @@ pub const Lanes = struct {
                 gpa.free(staged);
                 sn.staged_b = null;
                 sn.base = base;
+                sn.end = base + size;
             } else if (base != sn.base) {
                 try m.copyExtent(sn.base, base, sn.at);
             }
@@ -915,7 +919,7 @@ pub const Lanes = struct {
             kept.clearRetainingCapacity();
             rows.clearRetainingCapacity();
             try rows.appendSlice(gpa, live);
-            for (self.snaps.items) |sn| if (!sn.stale) {
+            for (self.snaps.items) |sn| if (!sn.stale and sn.staged_b == null) {
                 try kept.append(gpa, .{ sn.base, sn.at, sn.end });
                 try rows.append(gpa, .{ sn.base, sn.base + sn.at });
             };
@@ -936,7 +940,7 @@ pub const Lanes = struct {
                 return sn.base;
             };
             const victim = for (self.snaps.items) |sn| {
-                if (!sn.stale and sn != source and !clashes(live, sn.base, sn.base + sn.at)) break sn;
+                if (!sn.stale and sn.staged_b == null and sn != source and !clashes(live, sn.base, sn.base + sn.at)) break sn;
             } else if (source) |sn| (if (!sn.stale and !clashes(live, sn.base, sn.base + sn.at)) sn else return error.ContextFull) else return error.ContextFull;
             noteStale(victim, "a placement needed its room (oldest first)");
             victim.stale = true;
@@ -950,7 +954,7 @@ pub const Lanes = struct {
 
     /// Whether a kept state other than `except` and its shorter siblings has rows in [lo, hi); a longer one may be another conversation's.
     fn keptOver(self: *const Lanes, lo: usize, hi: usize, except: *const Snap) bool {
-        for (self.snaps.items) |sn| if (sn != except and !sn.stale and (sn.base != except.base or sn.at > except.at) and sn.base < hi and lo < sn.base + sn.at) return true;
+        for (self.snaps.items) |sn| if (sn != except and !sn.stale and sn.staged_b == null and (sn.base != except.base or sn.at > except.at) and sn.base < hi and lo < sn.base + sn.at) return true;
         return false;
     }
 
@@ -963,7 +967,7 @@ pub const Lanes = struct {
 
     /// Kept states with rows in [lo, hi) go stale (a stream writes there), `except` aside.
     fn staleOver(self: *Lanes, lo: usize, hi: usize, except: ?*Snap) void {
-        for (self.snaps.items) |sn| if (sn != except and sn.base < hi and lo < sn.base + sn.at) {
+        for (self.snaps.items) |sn| if (sn != except and sn.staged_b == null and sn.base < hi and lo < sn.base + sn.at) {
             if (!sn.stale) noteStale(sn, "a stream writes over its rows");
             sn.stale = true;
         };
@@ -1203,9 +1207,16 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
     var kept: std.AutoHashMapUnmanaged(u64, cuda.DeviceBuffer) = .empty; // rank 0's kept states, this rank's part
     defer {
         var ki = kept.valueIterator();
-        while (ki.next()) |b| b.free();
+        while (ki.next()) |b| if (b.ptr != 0) b.free();
         kept.deinit(gpa);
     }
+    // states read back from disk: their compressed rows wait on the host until rank 0 places them (snap_restore)
+    var staged: std.AutoHashMapUnmanaged(u64, []u8) = .empty;
+    defer {
+        var si = staged.valueIterator();
+        while (si.next()) |b| gpa.free(b.*);
+        staged.deinit(gpa);
+    }
     while (true) {
         // the next primitive, polled for 20 ms before the read blocks (rank 0 sends it a fraction of a millisecond
         // after this rank's GPU goes idle in a decode; a sleeping thread would add its core's wake-up to every frame)
@@ -1346,7 +1357,10 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                 const to: usize = @intCast(try r.int(u64));
                 const at: usize = @intCast(try r.int(u64));
                 const b = kept.get(id) orelse return error.UnknownSnapshot; // rank 0 restores only states both ranks keep
-                if (from != to and b.ptr != 0) m.copyExtent(from, to, at) catch |err| refused(err);
+                if (staged.fetchRemove(id)) |kv| { // read back from disk: its rows go where rank 0 placed them
+                    m.importExtent(to, at, kv.value) catch |err| refused(err);
+                    gpa.free(kv.value);
+                } else if (from != to and b.ptr != 0) m.copyExtent(from, to, at) catch |err| refused(err);
                 if (b.ptr != 0) m.snapCopy(s, b.ptr, false) catch |err| refused(err);
             },
             .snap_drop => {
@@ -1355,6 +1369,7 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                     var b = kv.value;
                     if (b.ptr != 0) b.free();
                 }
+                if (staged.fetchRemove(id)) |kv| gpa.free(kv.value);
             },
             .snap_persist => {
                 const id = try r.int(u64);
@@ -1430,9 +1445,29 @@ pub fn follow(gpa: std.mem.Allocator, m: *Model) !void {
                         const n_b = std.c.pread(fd, host_b.ptr, b_bytes, @intCast(4096 + a_bytes));
                         if (n == a_bytes and n_b == b_bytes) {
                             m.ctx.makeCurrent() catch continue;
-                            const sn_b = cuda.DeviceBuffer{ .d = m.ctx.d, .ptr = 0, .len = 0 };
-                            m.importExtent(base, at, host_b) catch continue;
-                            kept.put(gpa, id, sn_b) catch continue;
+                            // this rank's own state part on the device (restored by snap_restore as for a kept state);
+                            // the compressed rows stay staged: `base` is not where rank 0 places them (it places a
+                            // recalled state in fillOpen), so importing here wrote over other rows
+                            _ = base;
+                            var buf_a = cuda.DeviceBuffer.alloc(m.ctx.d, a_bytes) catch continue;
+                            m.ctx.d.check(m.ctx.d.api.cuMemcpyHtoD_v2(buf_a.ptr, host_a.ptr, a_bytes), "cuMemcpyHtoD") catch {
+                                buf_a.free();
+                                continue;
+                            };
+                            const rows = gpa.dupe(u8, host_b) catch {
+                                buf_a.free();
+                                continue;
+                            };
+                            staged.put(gpa, id, rows) catch {
+                                gpa.free(rows);
+                                buf_a.free();
+                                continue;
+                            };
+                            kept.put(gpa, id, buf_a) catch {
+                                if (staged.fetchRemove(id)) |kv| gpa.free(kv.value);
+                                buf_a.free();
+                                continue;
+                            };
                         }
                     }
                 }
@@ -1570,3 +1605,24 @@ test "a prompt with images does not cut in between another pass's pieces" {
     try std.testing.expectError(error.FillBusy, ln.prefillPart(&short, 1));
     try std.testing.expect(ln.paused == null and ln.fill.?.s == &long); // the pass in pieces stays as it was
 }
+
+test "a state read back from disk holds no rows until placed: placement keeps clear of other kept rows" {
+    var m: Model = undefined;
+    m.pool_cap = 1 << 20;
+    var ln: Lanes = .{ .gpa = std.testing.allocator, .m = &m, .peer = null };
+    defer ln.snaps.deinit(std.testing.allocator);
+    var rows: [1]u8 = .{0};
+    // A kept at the pool start; B read back from disk (staged, its base a placeholder 0)
+    var a: Snap = .{ .id = 0, .at = 12288, .base = 0, .end = 14336, .buf = undefined };
+    var b: Snap = .{ .id = 1, .at = 24576, .base = 0, .end = 0, .buf = undefined, .staged_b = &rows };
+    try ln.snaps.append(std.testing.allocator, &a);
+    try ln.snaps.append(std.testing.allocator, &b);
+    // B's placeholder rows never count: nothing is over A's tail on its account, and nothing writing there stales B
+    try std.testing.expect(!ln.keptOver(a.base + a.at, a.end, &a));
+    ln.staleOver(0, 30720, &a);
+    try std.testing.expect(!b.stale);
+    // B's placement (source null: it has no rows to keep) lands clear of A's rows, and A stays live
+    const base = try ln.placeKept(&.{}, 28672, null);
+    try std.testing.expect(base >= a.base + a.at);
+    try std.testing.expect(!a.stale);
+}

```

## Deterministic repro (benchmarks/repro_recall_clobber.py)
```python
#!/usr/bin/env python3
"""Deterministic repro: a learned (disk) prompt state recalled after another state was kept corrupts that kept state.

Run right after an engine restart (empty RAM prompt cache; the Imprint on disk keeps shared_22000 from earlier runs).
Steps, all direct on :8888, greedy, thinking off:
  1 A cold   : fresh 12K corpus A (nonce) -> kept in RAM (the first extent, base 0 after a restart)
  2 A warm   : must answer A's first-class cap (resumes at 12288 from RAM)
  3 B recall : shared_22000 prompt -> its state read back from disk ("read 24576 learned tokens from disk")
  4 A warm   : RED if A's answer changed (A's compressed rows overwritten by B's import), GREEN if still correct
  5 B warm   : B must answer shared_22000's cap (434)
Exit 0 = green, 1 = red, 2 = precondition not met (no disk recall, or step 2 wrong).
usage: repro_recall_clobber.py [--tier 12000]
"""
import argparse, json, random, subprocess, sys, time
import httpx

P88 = "http://127.0.0.1:8888"
SYS = "You are a senior systems engineer reviewing clustered code."
Q = "What is the default cap of the first class? Number only."


def code_corpus(tokens, seed):  # identical to run_omni_scenario_1h.code_corpus
    r = random.Random(seed)
    out, n, i = [f"# module {seed}\n"], 0, 0
    while n < tokens:
        name = f"Svc_{seed}_{i}"
        c = (f"class {name}:\n    def __init__(self, cap: int = {r.randint(1, 999)}):\n        self.cap = cap\n        self.items = []\n\n"
             f"    def push(self, x):\n        if len(self.items) >= self.cap:\n            raise OverflowError('{name} full')\n        self.items.append(x)\n\n"
             f"    def drain(self, k: int = {r.randint(1, 64)}):\n        out, self.items = self.items[:k], self.items[k:]\n        return out\n\n")
        out.append(c)
        n += len(c) // 4
        i += 1
    return "".join(out)


def first_cap(seed):
    return str(random.Random(seed).randint(1, 999))


c = httpx.Client(timeout=900)


def ask(seed, tier):
    body = {"model": "current", "messages": [{"role": "system", "content": SYS},
                                             {"role": "user", "content": f"Codebase:\n```python\n{code_corpus(tier, seed)}\n```\nQuestion: {Q}"}],
            "max_tokens": 16, "reasoning_effort": "none", "temperature": 0, "seed": 1, "stream": False}
    o = c.post(P88 + "/v1/chat/completions", json=body).json()
    u = o["usage"]
    return (u.get("prompt_tokens_details") or {}).get("cached_tokens") or 0, (o["choices"][0]["message"]["content"] or "").strip()


def disk_reads(since):
    out = subprocess.run(["docker", "logs", "--since", since, "dsv41-rank0"], capture_output=True, text=True)
    return [l for l in (out.stdout + out.stderr).splitlines() if "learned tokens from disk" in l]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tier", type=int, default=12000)
    a = ap.parse_args()
    A, B = f"clobberA_{time.time_ns()}", "shared_22000"
    ta, tb = first_cap(A), first_cap(B)
    since = time.strftime("%Y-%m-%dT%H:%M:%S")
    res = {"A": A, "truth_A": ta, "truth_B": tb}
    res["1_A_cold"] = ask(A, a.tier)
    res["2_A_warm"] = ask(A, a.tier)
    res["3_B"] = ask(B, 22000)
    res["disk_reads"] = disk_reads(since)
    res["4_A_warm"] = ask(A, a.tier)
    res["5_B_warm"] = ask(B, 22000)
    print(json.dumps(res, ensure_ascii=False, indent=1))
    if res["2_A_warm"][1] != ta or res["2_A_warm"][0] == 0 or not res["disk_reads"]:
        print("PRECONDITION NOT MET"); sys.exit(2)
    ok = res["4_A_warm"][1] == ta and res["4_A_warm"][0] > 0 and res["5_B_warm"][1] == tb
    print("GREEN" if ok else "RED"); sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()

```
Result: x3gm 72f543f2 RED (A answer 653 -> 434 after recall of shared_22000); p23 GREEN (527 stays 527).

## Leak replay (run_s4_leak_replay.py, 18 leaking S4 requests x10, streaming, no seed; phase B adds tools-bearing background with a canary tool)
- x3gm: idle 0/180, with tools traffic 9/180 (all 12K tier, canary never named; one leak named a background request's class)
- p23: idle 0/180, with tools traffic 0/180; foreign class names 0/360

## Full regressions on p23
1. 03:27 run (not restarted before): all gates except Node1 MemAvailable min 2.977 GiB for 1 s (coincided with a 196608-token Imprint learn write); S4 DSML 0/63 (p22: 18/67, round3 B: 10/67).
2. 08:50 rerun (no restart; Chromium agent task + 3 daily cron agent runs overlapped 08:58-09:10): ABORT at 22 min on Node1 swap +528 MiB.
3. ABBA memory control p22/p23/p23/p22 (restart each arm, 20 min main load, same seed): verdict NO_BINARY_EFFECT. Node1 min p22 3.231/3.205, p23 3.153/3.048; <3.0 s 0 all arms; swap growth ~0 all arms; learned 118-127 / recalled 14-22 per arm; S4 DSML p22 2/33, 1/30; p23 0/24, 0/28.
4. 16:41 clean full regression (restart, 5 min idle, no other work, no external traffic): PASS. Cron verdict text:

## Response

✅ PASS：p23-recallfix 在乾淨狀態下的完整回歸，所有判定條件都成立。不過記憶體最低點與 swap 增量都很接近門檻，餘裕很薄。

- **流程**：16:36 重啟雙機，閒置 5 分鐘後於 16:41:49 開跑，17:45:37 跑完（`=== done`）。`events.jsonl` 沒有 ABORT，`swap_baseline` 已讀到兩台的真實數值。這段時間 8888 和 8889 都沒有外部 POST，結果沒有被其他流量干擾。
- **修正驗證（S4 不帶工具、回覆內容含 DSML）**：
  - 本次 0/62。暖快取 0/60、冷快取 0/2；按標籤分是 hit 0/34、low 0/28。
  - 第一次 p23：0/63。
  - p22-x3gm：18/67（hit 10、low 8，全落在暖快取）。
  - 非工具請求的 DSML 只出現在 M4 的 2 筆，第一次 p23 與 p22 也都有這 2 筆，屬於既有情況。
  - rank0 log：`read learned tokens from disk` 50 次，`learned to disk` 248 次。
  - 兩個閒置後重訪的長 session 都從磁碟讀回：30k 那個 36864/40192 tokens 命中、TTFT 13.6s；50k 那個 61440/72408 命中、TTFT 10.35s。第一次 p23 分別是 18.5s、24.1s。
- **S4 有效數**：44/62。無效的 18 筆全是 length 截斷、只有推理沒有正文，沒有一筆是 DSML。第一次 p23 46/63，p22 30/67。
- **30 題**：28/30，錯的正是 `math_1_mod` 和 `mmlu_6_calc_circuit`，三次結果相同。
- **錯誤閘**：引擎 5xx 與截斷 0、帶工具 DSML 0、工具參數無法解析 0、S1 工具 108/108。
- **P0 探針**：41/41 全過，兩次 burst 都沒有拒絕 P0。
  - TTFT p50 1.35s、p95 9.78s、最大 10.85s。
  - 第一次 p23：0.61 / 7.38 / 13.06s；p22：1.15 / 5.45 / 15.32s。
  - 本次 p50 比第一次 p23 慢，但不是判定條件，原因也還沒查。
- **needle（252K）**：找到，TTFT 157.0s。第一次 p23 158.4s，p22 172.3s。
- **主負載（快取狀態不同，不能直接比）**：
  - 有效交付 578/598（扣除 429），共完成 669 筆，429 有 7 筆，全是 ≤0.02s 的快速拒絕（S1 1、S2 3、S3a 2、S5 1）。
  - 第一次 p23：766/785、完成 862、429 0 筆。
  - p22：581/620、完成 689、429 1 筆。
- **decode gate**：rc=0。
  - sweep 中位數 87.56 tok/s（門檻 85.10），MTP 接受率 0.737。
  - 每個 rep 的數字：
    - C2：111.3、112.8、117.1（中位數 112.84，門檻 111.36；rep0 略低於門檻，但中位數有過）
    - C4：144.3、145.0、147.8（144.95，門檻 142.34）
    - C8：155.5、152.7、155.2（155.18，門檻 149.83）
  - 第一次 p23：C2 114.07、C4 148.0、C8 150.5。p22 當時 rc=1，C4 只有 141.97。
- **記憶體（Node1，取樣間隔 1 秒，3824 秒）**：
  - 最低 3.006 GiB、p1 3.092、中位數 3.388，低於 3.0 GiB 0 秒。
  - swap 增量 56.6 MiB（telemetry 數字；`mem.jsonl` 頭尾差 36.9、最高 58.4），vmstat pswpout 增加 14928 頁（約 58 MiB）。rank0 VmSwap 一直是 0。
  - Node2 最低 3.92 GiB，swap 增量 0。
  - 最低點在 17:15:17.6，和 rank0 在 17:15:18.1 的 `learned 151552 tokens to disk` 寫入相差不到 1 秒，屬於 Imprint 寫入造成的一秒低谷，不是持續下滑。
  - 第一次 p23 最低 2.98、swap +23.9 MiB；p22 最低 3.35、swap −3.3 MiB。
- **時脈**：負載期間 ≥2350 MHz 佔 92.1%，Node1 p50 2424 MHz，最高溫 80°C。第一次 p23 63.9%，p22 55.8%。仍低於 1 小時 marathon 的 95% 門檻，但不在這次的 PASS 條件內。
- **crash／重啟／OOM**：crash 行 rank0 與 rank1 皆 0；RestartCount 兩台都是 0，容器啟動時間是開跑前的 16:36，之後沒變；OOM 兩台皆 0。

下一步：送 Opus 5.5 + Astra 雙審查，通過後打 tag `v2b2-p23-recallfix`、更新 README 與報告、提交上游。


## Clean run runner.log
```
2026-12-20 16:41:51 === p23-recallfix full regression start; model DeepSeek-V4.1-Flash-1214-TF; live md5 3a2389a5 (expect 3a2389a5); X3GM env rank0=1 rank1=1; imprint-1214 states 4003; n1 5.19 GiB, n2 6.56 GiB, swap n1 1.16 GiB, swap n2 0.85 GiB; rank0 0 rank1 0 ===
2026-12-20 17:31:34 scenario rc=0 ([17:31:33 + 49.7m] run_done {"elapsed_min": 49.7, "abort": []}); n1 3.33 GiB, n2 4.15 GiB, swap n1 1.21 GiB, swap n2 0.85 GiB
2026-12-20 17:31:34 summary rc=0
2026-12-20 17:35:35 decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 87.56, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 79.87, "sweep_greedy_max": 95.74, "c2_agg": 112.84, "c2_streams_ok": true, "c4_agg": 144.95, "c4_streams_ok": true, "c8_agg": 155.18, "c8_streams_ok": true, "checks": {"sweep_gree)
2026-12-20 17:45:36 idle tail end: n1 3.38 GiB, n2 4.17 GiB, swap n1 1.19 GiB, swap n2 0.85 GiB
2026-12-20 17:45:37 crash lines since start: rank0 0 rank1 0; rank0 0 rank1 0; OOM kills n1 0 n2 0
2026-12-20 17:45:37 === done; p23-recallfix left serving ===
2026-12-20 17:45:37 === runner exit ===
Triggered job: p23-recallfix 乾淨完整回歸結論 (dfdc4afaab91)
  Next run: 2026-12-20T18:35:27.435263+08:00
  Ran now: succeeded.

```
## scenario_summary.log
```
{
 "run": "/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/p23_recallfix_fullreg_clean_20261220_1641/scenario",
 "scenarios": {
  "BURST": {
   "n": 36,
   "status": {
    "429": 20,
    "200": 16
   },
   "valid": 16,
   "finish": {
    "null": 20,
    "stop": 16
   },
   "ttft_p50": 10.509,
   "ttft_p95": 27.35,
   "wall_p50": 0.015,
   "wall_p95": 27.168,
   "cancelled": {}
  },
  "CANCEL100K": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "null": 2
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 50.213,
   "wall_p95": 50.213,
   "cancelled": {
    "prefill": 2
   }
  },
  "CUTIN": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "length": 2
   },
   "ttft_p50": 0.655,
   "ttft_p95": 0.655,
   "wall_p50": 0.815,
   "wall_p95": 0.815,
   "cancelled": {}
  },
  "M1": {
   "n": 20,
   "status": {
    "200": 17,
    "400": 3
   },
   "valid": 0,
   "finish": {
    "stop": 17,
    "null": 3
   },
   "ttft_p50": 0.289,
   "ttft_p95": 1.101,
   "wall_p50": 3.062,
   "wall_p95": 4.336,
   "cancelled": {}
  },
  "M2": {
   "n": 28,
   "status": {
    "200": 28
   },
   "valid": 0,
   "finish": {
    "stop": 23,
    "length": 5
   },
   "ttft_p50": 0.459,
   "ttft_p95": 6.976,
   "wall_p50": 46.568,
   "wall_p95": 145.77,
   "cancelled": {}
  },
  "M2v": {
   "n": 2,
   "status": {
    "200": 2
   },
   "valid": 0,
   "finish": {
    "stop": 2
   },
   "ttft_p50": 0.421,
   "ttft_p95": 0.421,
   "wall_p50": 0.676,
   "wall_p95": 0.676,
   "cancelled": {}
  },
  "M3": {
   "n": 13,
   "status": {
    "200": 12,
    "400": 1
   },
   "valid": 0,
   "finish": {
    "stop": 12,
    "null": 1
   },
   "ttft_p50": 0.109,
   "ttft_p95": 0.185,
   "wall_p50": 0.146,
   "wall_p95": 0.457,
   "cancelled": {}
  },
  "M4": {
   "n": 8,
   "status": {
    "200": 8
   },
   "valid": 6,
   "finish": {
    "tool_calls": 6,
    "stop": 2
   },
   "ttft_p50": 9.287,
   "ttft_p95": 28.475,
   "wall_p50": 11.559,
   "wall_p95": 32.755,
   "cancelled": {}
  },
  "M4b": {
   "n": 4,
   "status": {
    "200": 4
   },
   "valid": 4,
   "finish": {
    "tool_calls": 2,
    "stop": 2
   },
   "ttft_p50": 34.459,
   "ttft_p95": 35.218,
   "wall_p50": 38.574,
   "wall_p95": 58.607,
   "cancelled": {}
  },
  "M5": {
   "n": 10,
   "status": {
    "200": 10
   },
   "valid": 10,
   "finish": {
    "tool_calls": 9,
    "stop": 1
   },
   "ttft_p50": 6.738,
   "ttft_p95": 28.087,
   "wall_p50": 17.755,
   "wall_p95": 63.921,
   "cancelled": {}
  },
  "NEEDLE": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 1,
   "finish": {
    "stop": 1
   },
   "ttft_p50": 157.02,
   "ttft_p95": 157.02,
   "wall_p50": 161.12,
   "wall_p95": 161.12,
   "cancelled": {}
  },
  "P0": {
   "n": 41,
   "status": {
    "200": 41
   },
   "valid": 41,
   "finish": {
    "stop": 41
   },
   "ttft_p50": 1.352,
   "ttft_p95": 9.778,
   "wall_p50": 2.044,
   "wall_p95": 12.469,
   "cancelled": {}
  },
  "S1": {
   "n": 98,
   "status": {
    "200": 97,
    "429": 1
   },
   "valid": 96,
   "finish": {
    "tool_calls": 84,
    "stop": 12,
    "length": 1,
    "null": 1
   },
   "ttft_p50": 9.241,
   "ttft_p95": 49.207,
   "wall_p50": 37.201,
   "wall_p95": 136.161,
   "cancelled": {}
  },
  "S2": {
   "n": 102,
   "status": {
    "200": 99,
    "429": 3
   },
   "valid": 99,
   "finish": {
    "tool_calls": 99,
    "null": 3
   },
   "ttft_p50": 2.51,
   "ttft_p95": 9.27,
   "wall_p50": 7.477,
   "wall_p95": 15.865,
   "cancelled": {}
  },
  "S3a": {
   "n": 238,
   "status": {
    "200": 236,
    "429": 2
   },
   "valid": 236,
   "finish": {
    "stop": 236,
    "null": 2
   },
   "ttft_p50": 0.193,
   "ttft_p95": 5.949,
   "wall_p50": 1.913,
   "wall_p95": 11.89,
   "cancelled": {}
  },
  "S3b": {
   "n": 46,
   "status": {
    "200": 46
   },
   "valid": 46,
   "finish": {
    "tool_calls": 46
   },
   "ttft_p50": 0.626,
   "ttft_p95": 5.089,
   "wall_p50": 7.241,
   "wall_p95": 16.415,
   "cancelled": {}
  },
  "S4": {
   "n": 62,
   "status": {
    "200": 62
   },
   "valid": 44,
   "finish": {
    "stop": 1,
    "length": 61
   },
   "ttft_p50": 1.592,
   "ttft_p95": 22.167,
   "wall_p50": 48.889,
   "wall_p95": 88.188,
   "cancelled": {}
  },
  "S5": {
   "n": 53,
   "status": {
    "200": 52,
    "429": 1
   },
   "valid": 52,
   "finish": {
    "stop": 52,
    "null": 1
   },
   "ttft_p50": 4.567,
   "ttft_p95": 43.54,
   "wall_p50": 6.745,
   "wall_p95": 46.111,
   "cancelled": {}
  },
  "S6": {
   "n": 6,
   "status": {
    "200": 6
   },
   "valid": 5,
   "finish": {
    "stop": 4,
    "length": 2
   },
   "ttft_p50": 4.099,
   "ttft_p95": 5.427,
   "wall_p50": 311.411,
   "wall_p95": 608.323,
   "cancelled": {}
  },
  "S7": {
   "n": 64,
   "status": {
    "200": 63,
    "429": 1
   },
   "valid": 0,
   "finish": {
    "null": 64
   },
   "ttft_p50": 1.076,
   "ttft_p95": 5.765,
   "wall_p50": 8.575,
   "wall_p95": 49.175,
   "cancelled": {
    "prefill": 20,
    "thinking": 14,
    "content": 11,
    "tool_args": 18
   }
  },
  "pre_cancel_100k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 25.126,
   "wall_p95": 25.126,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_cancel_32k": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "null": 1
   },
   "ttft_p50": null,
   "ttft_p95": null,
   "wall_p50": 15.23,
   "wall_p95": 15.23,
   "cancelled": {
    "prefill": 1
   }
  },
  "pre_xhigh": {
   "n": 1,
   "status": {
    "200": 1
   },
   "valid": 0,
   "finish": {
    "stop": 1
   },
   "ttft_p50": 0.196,
   "ttft_p95": 0.196,
   "wall_p50": 0.383,
   "wall_p95": 0.383,
   "cancelled": {}
  }
 },
 "gates": {
  "main_valid_delivery_excl_429": "578/598",
  "main_429": {
   "n": 7,
   "wall": [
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.01,
    0.02
   ]
  },
  "engine_failures(5xx or truncated 200)": [],
  "dsml_leak_with_tools_active": [],
  "tool_args_unparsable": 0,
  "bad_log_lines": [],
  "abort": [],
  "preflight_done": [
   {
    "int_effort_400": true,
    "xhigh_200": true,
    "xhigh_engine": {
     "prompt": 40,
     "cached": 0,
     "thinking": true,
     "effort": "xhigh",
     "tokens": 15,
     "finish": "stop"
    },
    "over_context_4xx": true,
    "over_context_status": 400,
    "malformed_json_4xx": true,
    "malformed_json_status": 400,
    "cancel_32k_release_s": 11.4,
    "cancel_32k_cancelled": "prefill",
    "cancel_100k_release_s": 6.05,
    "cancel_100k_cancelled": "prefill",
    "bad_lines": 0,
    "t": 49.3
   }
  ],
  "M1_done": [
   {
    "ok": 20,
    "n": 20,
    "fails": [],
    "t": 353.5
   }
  ],
  "M3_done": [
   {
    "ok": 13,
    "n": 13,
    "fails": [],
    "t": 359.0
   }
  ],
  "M6_done": [
   {
    "rc": 0,
    "summary": "mock loop fallback: 7/7 pass",
    "t": 364.1
   }
  ],
  "burst1_done": [
   {
    "status_by_prio": {
     "p2:200": 6,
     "p2:429": 10,
     "p0:200": 2
    },
    "reject_wall_s": [
     0.004,
     0.007,
     0.008,
     0.008,
     0.009,
     0.009,
     0.009,
     0.01,
     0.011,
     0.012
    ],
    "p0_rejected": 0,
    "t": 920.8
   }
  ],
  "burst2_done": [
   {
    "status_by_prio": {
     "p0:200": 6,
     "p1:200": 2,
     "p1:429": 4,
     "p2:429": 6
    },
    "reject_wall_s": [
     0.009,
     0.009,
     0.01,
     0.012,
     0.013,
     0.013,
     0.013,
     0.015,
     0.016,
     7.933
    ],
    "p0_rejected": 0,
    "t": 2257.9
   }
  ],
  "needle_done": [
   {
    "found": true,
    "ttft": 157.02,
    "prompt_tokens": 252337,
    "min_n1_mem": 3.2636260986328125,
    "min_n2_mem": 4.294883728027344,
    "t": 1262.7
   }
  ],
  "cancel100k_done": [
   {
    "after": 20.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 1760.9
   },
   {
    "after": 40.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 1880.7
   }
  ],
  "revisit_done": [
   {
    "session": "sess0_30k",
    "idle_s": 1216,
    "prompt": 40192,
    "cached": 36864,
    "ttft": 13.576,
    "disk_reads": [
     [
      2119.7,
      36864
     ],
     [
      2133.2,
      14336
     ],
     [
      2152.0,
      14336
     ]
    ],
    "t": 2158.9
   },
   {
    "session": "sess1_50k",
    "idle_s": 1613,
    "prompt": 72408,
    "cached": 61440,
    "ttft": 10.35,
    "disk_reads": [
     [
      2590.9,
      61440
     ],
     [
      2613.7,
      2048
     ],
     [
      2619.8,
      24576
     ]
    ],
    "t": 2622.8
   }
  ],
  "final_checks": [
   {
    "close_wait_8888_8889": 0,
    "probes": [
     0.086,
     0.085,
     0.089,
     0.09,
     0.084
    ],
    "cutin_short_ttft": 0.655,
    "n1_mem": 3.3002777099609375,
    "n1_swap": 1242.70703125,
    "n2_mem": 4.108451843261719,
    "n2_swap": 867.85546875,
    "imprint_files": 3964,
    "t": 2981.5
   }
  ],
  "omni_standard_done": [
   {
    "rc": 0,
    "s": 28.6,
    "t": 77.9
   }
  ],
  "full_eval_done": [
   {
    "rc": 0,
    "s": 267.1,
    "t": 345.0
   }
  ],
  "S1_tool_ok": "108/108",
  "P0_probe": {
   "n": 41,
   "ok": 41,
   "ttft_p50": 1.352,
   "ttft_p95": 9.778,
   "ttft_max": 10.85
  },
  "mem": {
   "n1_min": 3.01,
   "n2_min": 3.92,
   "n1_swap_delta_mib": 56.6,
   "n2_swap_delta_mib": 0.0
  }
 },
 "xfail": {
  "S2_all_reasoning": "0/102",
  "S3b_empty_length": "0/46",
  "M4b_budget_cut_to_tool": [
   [
    "budget0|tools=True",
    false
   ],
   [
    "budget1024|tools=True",
    true
   ],
   [
    "budget0|tools=False",
    false
   ],
   [
    "budget1024|tools=False",
    false
   ]
  ]
 },
 "observe": {
  "clock_loaded": {
   "ticks": 2786,
   "ge2350_pct": 92.1,
   "n1_clock_p50": 2424,
   "n1_temp_max": 80
  },
  "S3a_rewritten": "236/238",
  "S5_vision_ok": "52/53",
  "S5_turn2_cached": 8192,
  "S6_correct": "4/6",
  "S7_proxy_release_s": {
   "prefill": 0.8,
   "thinking": 0.5,
   "content": 0.8,
   "tool_args": 0.8
  },
  "loop_shadow_all": "0/839",
  "thinking_requests": 353,
  "M2_reasoning_tokens_by_effort": {
   "none": 0,
   "minimal": 460,
   "low": 497,
   "medium": 498,
   "high": 611,
   "xhigh": 504,
   "max": 700
  },
  "M2_correct_by_effort": {
   "none": "3/4",
   "minimal": "4/4",
   "low": "4/4",
   "medium": "3/4",
   "high": "3/4",
   "xhigh": "3/4",
   "max": "3/4"
  },
  "main_load_completed": 669,
  "S1_cached_ratio_p50": 0.938
 }
}

```
## decode_gate.log tail
```
sweep 0 0 96.4 288/375 ext 0
sweep 0 1 94.9 282/356 ext 0
sweep 0 2 92.1 280/367 ext 0
sweep 0 3 88.6 275/373 ext 0
sweep 0 4 79.6 265/403 ext 0
sweep 0 5 89.5 278/355 ext 0
sweep 0 6 84.7 274/390 ext 0
sweep 0 7 78.6 263/366 ext 0
sweep 0 8 81.9 264/389 ext 0
sweep 1 0 95.7 288/375 ext 0
sweep 1 1 92.4 282/356 ext 0
sweep 1 2 86.2 280/367 ext 0
sweep 1 3 87.6 275/374 ext 0
sweep 1 4 81.3 265/401 ext 0
sweep 1 5 85.2 278/358 ext 0
sweep 1 6 84.6 274/390 ext 0
sweep 1 7 82.3 262/366 ext 0
sweep 1 8 80.4 264/389 ext 0
sweep 2 0 92.1 288/375 ext 0
sweep 2 1 93.2 282/356 ext 0
sweep 2 2 91.9 280/367 ext 0
sweep 2 3 85.3 275/373 ext 0
sweep 2 4 81.8 265/401 ext 0
sweep 2 5 90.8 278/355 ext 0
sweep 2 6 86.0 274/390 ext 0
sweep 2 7 79.9 262/366 ext 0
sweep 2 8 81.8 264/389 ext 0
c2 0 111.3 2/2 streams ok ext 0
c4 0 144.3 4/4 streams ok ext 0
c8 0 155.5 8/8 streams ok ext 0
c2 1 112.8 2/2 streams ok ext 0
c4 1 145.0 4/4 streams ok ext 0
c8 1 152.7 8/8 streams ok ext 0
c2 2 117.1 2/2 streams ok ext 0
c4 2 147.8 4/4 streams ok ext 0
c8 2 155.2 8/8 streams ok ext 0
{"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 87.56, "sweep_mtp_accept": 0.7373, "sweep_greedy_min": 79.87, "sweep_greedy_max": 95.74, "c2_agg": 112.84, "c2_streams_ok": true, "c4_agg": 144.95, "c4_streams_ok": true, "c8_agg": 155.18, "c8_streams_ok": true, "checks": {"sweep_greedy_tps": {"value": 87.56, "need": 85.101, "baseline": 89.58, "ok": true}, "sweep_mtp_accept": {"value": 0.7373, "need": 0.7004, "baseline": 0.7373, "ok": true}, "c2_agg": {"value": 112.84, "need": 111.359, "baseline": 117.22, "ok": true}, "c4_agg": {"value": 144.95, "need": 142.3385, "baseline": 149.83, "ok": true}, "c8_agg": {"value": 155.18, "need": 149.834, "baseline": 157.72, "ok": true}}}

```

## ABBA verdict.log
```
r1_p22 {"kind": "p22", "n": 1342, "min": 3.231, "p1": 3.314, "median": 3.714, "s_lt30": 0, "s_lt28": 0, "swap_growth": -0.004, "r0_anon": [1.693, 2.8], "r0_swap_end": 0.0, "vm": {"pswpout": 30, "pswpin": 133, "pgscan_direct": 36200, "allocstall_normal": 0, "compact_stall": 142}, "abort": [], "main_valid": [328, 368], "s4_dsml": [2, 33], "learned": 127, "recalled": 14}
r2_p23 {"kind": "p23", "n": 1522, "min": 3.153, "p1": 3.221, "median": 3.625, "s_lt30": 0, "s_lt28": 0, "swap_growth": 0.0, "r0_anon": [1.708, 2.797], "r0_swap_end": 0.0, "vm": {"pswpout": 0, "pswpin": 43, "pgscan_direct": 27137, "allocstall_normal": 1, "compact_stall": 131}, "abort": [], "main_valid": [277, 315], "s4_dsml": [0, 24], "learned": 126, "recalled": 16}
r3_p23 {"kind": "p23", "n": 1364, "min": 3.048, "p1": 3.175, "median": 3.609, "s_lt30": 0, "s_lt28": 0, "swap_growth": -0.001, "r0_anon": [1.734, 2.895], "r0_swap_end": 0.0, "vm": {"pswpout": 0, "pswpin": 17, "pgscan_direct": 34488, "allocstall_normal": 0, "compact_stall": 151}, "abort": [], "main_valid": [318, 353], "s4_dsml": [0, 28], "learned": 125, "recalled": 22}
r4_p22 {"kind": "p22", "n": 1338, "min": 3.205, "p1": 3.286, "median": 3.644, "s_lt30": 0, "s_lt28": 0, "swap_growth": 0.0, "r0_anon": [1.755, 2.854], "r0_swap_end": 0.0, "vm": {"pswpout": 0, "pswpin": 4, "pgscan_direct": 27901, "allocstall_normal": 0, "compact_stall": 119}, "abort": [], "main_valid": [313, 362], "s4_dsml": [1, 30], "learned": 118, "recalled": 21}
VERDICT NO_BINARY_EFFECT memory differences within the A/A band (drift/state, not the fix)

```

## Earlier ABAB p20 vs p22-x3gm (idle, same session): decode no binary effect; needle cold TTFT x3gm 119.7/120.2 vs p20 128.2/135.3 s. The dual-review HOLD was about the unexplained no-tools DSML leak, now root-caused and fixed.

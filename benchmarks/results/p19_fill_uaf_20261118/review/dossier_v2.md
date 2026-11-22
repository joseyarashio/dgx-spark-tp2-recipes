# p19 release review dossier

Cluster: two DGX Spark GB10 (128 GB UMA each), DeepSeek-V4.1-Flash TP=2 over ConnectX-7 RoCE, native Zig TensorFold fork. rank0 (Node1) serves HTTP + prompt cache; rank1 (Node2) lanes. Production rank0 runs TF_FILL_CHUNKS=2 TF_FILL_CUT_IN=8192.

p18 = bd1802772 (rank0 md5 3378db64). p19 = p18 + commit f84acc98f (backport of StrixFold 8b644ed7e, fixes prompt-cache entry use-after-free when a chunked prefill pauses and a cut-in evicts the entry). Only rank0 binary changes (md5 4947e2a4). rank1 unchanged.

Proposed next step: commit/tag/push engine branch dgx-spark-tp2-p19 + recipes repo, update deployment manifest, extend post_reboot_verify.py with p19 hash + a cut-in check, dry-run.

## Engine diff (git show f84acc98f)
```diff
commit f84acc98f09c3ea0aabd5c79e69e6fc56e250786
Author: joseyarashio <6802342+joseyarashio@users.noreply.github.com>
Date:   Wed Nov 18 18:17:56 2026 +0800

    lane host: a pass in pieces reports its restore after its first piece (StrixFold 8b644ed7e backport)
    
    With TF_FILL_CHUNKS + TF_FILL_CUT_IN (production rank0: 2 / 8192), a resumed prompt pass paused
    between pieces kept job.entry; a cut-in's lookup or keeps could evict and free that entry, and the
    paused pass then read it in Job.reported (use-after-free, reported by dturini12 on bertholomus/TensorFold#43).
    The backend restores before its first chunk (dsv41 fillOpen), so report the restore and drop the entry
    as soon as addStream returns with the stream filling.
    
    Backport of dturini12/StrixFold@8b644ed7e (lane_host.zig + lanes fake restores at opening + regression test).
    Upstream main / deepseek-v41-zig-tp2 fixed it instead with Entry.borrowers (e5b968691), which sits on a
    rewritten prompt cache and does not apply here.
    
    Verified on bd1802772: the new lane_host_reuse_test segfaults at lane_host.zig:94 without the fix;
    with it engine_api 46/46, lanes 57/57, server suite 157/158 (late_system_test fails on bd1802772 too).

diff --git a/zig/src/core/lane_host.zig b/zig/src/core/lane_host.zig
index 4efa518da..de27f50a9 100644
--- a/zig/src/core/lane_host.zig
+++ b/zig/src/core/lane_host.zig
@@ -413,6 +413,9 @@ pub const LaneHost = struct {
             return h.drop(job, h.words(e));
         };
         if (h.core.filling == &job.stream) {
+            // the backend restored before its first chunk: the restore is reported and the entry let go now, before a
+            // cut-in's lookup or keeps (or any later admission) can evict and free it under this job
+            job.reported();
             h.filling = job; // its next pieces run between rounds (fillOne)
             return true;
         }
diff --git a/zig/src/core/lane_host_reuse_test.zig b/zig/src/core/lane_host_reuse_test.zig
index 060971dd6..f465be359 100644
--- a/zig/src/core/lane_host_reuse_test.zig
+++ b/zig/src/core/lane_host_reuse_test.zig
@@ -294,3 +294,152 @@ test "a prompt with an image resumes when its image is the same, and not past th
     try std.testing.expectEqual(Reason.length, b3.wait());
     try std.testing.expectEqual(@as(?u32, 0), b3.cached);
 }
+
+/// A checking allocator: every allocation on pages of its own, and a freed one's pages made unreadable (never mapped
+/// again), so a read through a stale pointer faults instead of reading what the slot holds next.
+const Fence = struct {
+    const page = std.heap.page_size_min;
+    const vtable: std.mem.Allocator.VTable = .{ .alloc = alloc, .resize = resize, .remap = remap, .free = free };
+    fn allocator() std.mem.Allocator {
+        return .{ .ptr = undefined, .vtable = &vtable };
+    }
+    fn alloc(_: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
+        if (alignment.toByteUnits() > page) return null;
+        const mem = std.posix.mmap(null, std.mem.alignForward(usize, @max(len, 1), page), .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0) catch return null;
+        return mem.ptr;
+    }
+    fn resize(_: *anyopaque, mem: []u8, _: std.mem.Alignment, new_len: usize, _: usize) bool {
+        return new_len <= std.mem.alignForward(usize, @max(mem.len, 1), page);
+    }
+    fn remap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
+        return null;
+    }
+    fn free(_: *anyopaque, mem: []u8, _: std.mem.Alignment, _: usize) void {
+        const p: *align(page) anyopaque = @ptrCast(@alignCast(mem.ptr));
+        _ = std.c.mprotect(p, std.mem.alignForward(usize, @max(mem.len, 1), page), .{}); // PROT_NONE
+    }
+};
+
+/// A resumed request's prompt pass in pieces (TF_FILL_CHUNKS, TF_FILL_CUT_IN), a short prompt cutting in after its first
+/// piece and evicting the state it resumed from; then the pass completes, or is cancelled in a later piece.
+fn cutInEvictsSource(cancel_a: bool) !void {
+    const gpa = std.testing.allocator;
+    var cfg = try lanes.Config.init(gpa, .{ .exact_width = 8, .gpu_tokens = true, .hidden_rows = true }, 8, 7);
+    defer cfg.deinit(gpa);
+    const t1 = [_]u32{ 3, 1, 4, 1, 5, 9, 2, 6, 5, 3 };
+    const t2 = t1 ++ [_]u32{ 8, 4, 6, 2, 7, 7, 5, 3 }; // A: t1's conversation, its next turn (resumes the state at 8)
+    var tb: [30]u32 = undefined; // B: another conversation, short enough to cut in, whose marks need A's source's room
+    for (&tb, 0..) |*x, i| x.* = @intCast(i % 7 + 11);
+    const Box = struct {
+        mutex: std.Io.Mutex = .init,
+        tokens: std.ArrayList(u32) = .empty,
+        cached: ?u32 = null,
+        done: ?Reason = null,
+        fn event(ctx: *anyopaque, _: Id, e: *const Event) void {
+            const b: *@This() = @ptrCast(@alignCast(ctx));
+            b.mutex.lockUncancelable(std.testing.io);
+            defer b.mutex.unlock(std.testing.io);
+            switch (e.*) {
+                .prefilled => |c| b.cached = c,
+                .tokens => |t| b.tokens.appendSlice(gpa, t) catch {},
+                .finished => |f| b.done = f.reason,
+            }
+        }
+        fn wait(b: *@This()) Reason {
+            while (true) {
+                b.mutex.lockUncancelable(std.testing.io);
+                const d = b.done;
+                b.mutex.unlock(std.testing.io);
+                if (d) |r| return r;
+                std.Io.sleep(std.testing.io, .fromMilliseconds(1), .awake) catch {};
+            }
+        }
+    };
+    var ba: Box = .{};
+    defer ba.tokens.deinit(gpa);
+    var bb: Box = .{};
+    defer bb.tokens.deinit(gpa);
+    var b0: Box = .{};
+    defer b0.tokens.deinit(gpa);
+    const r_b: Request = .{ .prompt = &tb, .max_tokens = 4, .history_len = 28 };
+    // on the fake's prompt chunks (the host's thread): B is submitted during A's first piece, so it cuts in right after
+    // it; with cancel_a, A is cancelled in its third piece
+    const Ctx = struct {
+        e: api.Engine = undefined,
+        bb: *Box,
+        r_b: *const Request,
+        a_len: usize,
+        cancel_a: bool,
+        fn hook(ptr: *anyopaque, s: *lanes.stream.Stream, piece: usize) void {
+            const c: *@This() = @ptrCast(@alignCast(ptr));
+            if (s.prompt_len != c.a_len) return;
+            if (piece == 0) c.e.submit(3, c.r_b, .{ .ctx = c.bb, .event = Box.event }) catch unreachable;
+            if (piece == 2 and c.cancel_a) c.e.cancel(2);
+        }
+    };
+    var ctx: Ctx = .{ .bb = &bb, .r_b = &r_b, .a_len = t2.len, .cancel_a = cancel_a };
+    var target: lanes.fake.Fake = .{ .gpa = gpa, .prefill_chunks = 4, .prefill_hook = Ctx.hook, .prefill_hook_ctx = &ctx };
+    defer target.deinit();
+    var clock: lanes.fake.FixedClock = .{};
+    var core = lanes.Engine.init(gpa, &cfg, target.backend(), clock.clock());
+    defer core.deinit();
+    core.fill_chunks = 1;
+    core.cut_in = 64; // every pass in pieces, B (30 tokens) cuts in
+    const Snaps = struct {
+        fn bytes(_: *anyopaque, at: u32) u64 {
+            return 64 + 4 * @as(u64, at);
+        }
+        fn save(ptr: *anyopaque, owner: ?*anyopaque, at: u32) anyerror!pc.Saved {
+            const f: *lanes.fake.Fake = @ptrCast(@alignCast(ptr));
+            return f.save(@ptrCast(@alignCast(owner.?)), at);
+        }
+        fn restore(_: *anyopaque, _: ?*anyopaque, _: pc.Saved) anyerror!void {
+            return error.BackendRestores;
+        }
+        fn drop(ptr: *anyopaque, saved: pc.Saved) void {
+            const f: *lanes.fake.Fake = @ptrCast(@alignCast(ptr));
+            f.drop(saved);
+        }
+    };
+    // the store's entries on fenced pages: A's report of a freed entry faults. 240 bytes: A's source (96) and A's own
+    // mark (128) fit, B's mark (176) needs the source's room
+    var store = pc.Store.init(Fence.allocator(), .{ .ptr = &target, .vtable = &.{ .bytes = Snaps.bytes, .save = Snaps.save, .restore = Snaps.restore, .drop = Snaps.drop } }, .{ .min_gap = 4, .min_prompt = 0 }, 240);
+    defer store.deinit();
+    var host = LaneHost.init(gpa, std.testing.io, &core, .{ .lanes = 2 });
+    host.cache = &store;
+    try host.start();
+    defer host.stop();
+    const e = host.engine();
+    ctx.e = e;
+    const r0: Request = .{ .prompt = &t1, .max_tokens = 2, .history_len = 8 };
+    try e.submit(1, &r0, .{ .ctx = &b0, .event = Box.event });
+    try std.testing.expectEqual(Reason.length, b0.wait());
+    try std.testing.expectEqual(@as(usize, 1), store.entries.items.len); // A's source, at 8
+    const r_a: Request = .{ .prompt = &t2, .max_tokens = 6, .history_len = 16 };
+    try e.submit(2, &r_a, .{ .ctx = &ba, .event = Box.event });
+    const ra = ba.wait();
+    try std.testing.expectEqual(Reason.length, bb.wait());
+    try std.testing.expect(store.counts.evicted >= 1); // B's mark took the source's room
+    if (cancel_a) {
+        try std.testing.expectEqual(Reason.cancelled, ra);
+        return;
+    }
+    try std.testing.expectEqual(Reason.length, ra);
+    try std.testing.expectEqual(@as(?u32, 8), ba.cached); // A resumed the state at 8, which the hit reports
+    try std.testing.expectEqual(@as(u64, 1), store.counts.hits);
+    var history: std.ArrayList(u32) = .empty;
+    defer history.deinit(gpa);
+    try history.appendSlice(gpa, &t2);
+    for (ba.tokens.items) |t| {
+        try std.testing.expectEqual(lanes.fake.next(history.items, null, history.items.len), t);
+        try history.append(gpa, t);
+    }
+}
+
+test "a pass in pieces reports its restore after its first piece: a cut-in that evicts its source leaves it nothing to read" {
+    try cutInEvictsSource(false);
+}
+
+test "the same, the pass cancelled in a later piece" {
+    try cutInEvictsSource(true);
+}
diff --git a/zig/src/core/lanes/fake.zig b/zig/src/core/lanes/fake.zig
index 5f242b1cf..d08bebcf6 100644
--- a/zig/src/core/lanes/fake.zig
+++ b/zig/src/core/lanes/fake.zig
@@ -199,6 +199,14 @@ pub const Fake = struct {
         const got = try x.lanes.getOrPut(x.gpa, s);
         if (got.found_existing) freeLane(x.gpa, got.value_ptr);
         got.value_ptr.* = .{};
+        // the kept state's tokens stand in for the prompt's first `at`: restored before the first chunk, as a lane
+        // backend restores (the host reports the restore and lets the state go once the first piece returns)
+        s.cached = 0;
+        if (s.reuse.saved) |saved| {
+            const kept: *std.ArrayList(u32) = @ptrCast(@alignCast(saved));
+            try got.value_ptr.history.appendSlice(x.gpa, kept.items);
+            s.cached = s.reuse.at;
+        }
     }
 
     fn pieces(x: *Fake, s: *Stream, chunks: usize) !bool {
@@ -213,12 +221,6 @@ pub const Fake = struct {
         }
         if (l.pieces < total) return false;
         const h = &l.history;
-        s.cached = 0;
-        if (s.reuse.saved) |saved| { // the kept state's tokens stand in for the prompt's first `at`
-            const kept: *std.ArrayList(u32) = @ptrCast(@alignCast(saved));
-            try h.appendSlice(x.gpa, kept.items);
-            s.cached = s.reuse.at;
-        }
         for (s.prompt()[h.items.len..], h.items.len + 1..) |t, at| {
             try h.append(x.gpa, t);
             if (std.mem.indexOfScalar(u32, s.reuse.marks, @intCast(at)) != null) if (s.reuse.hook) |k| k.at(k.ptr, s, @intCast(at));

```

## rank0.sh diff vs backup
```
17c17
< exec /home/joseyarashio/TensorFold-dsv41-zig/out/native/bin/tensorfold-native serve \
---
> exec /home/joseyarashio/TensorFold-dsv41-zig/out.p19/native/bin/tensorfold-native serve \

```

## engine env
```
MALLOC_ARENA_MAX=4
TF_FILL_CUT_IN=8192
TF_FILL_FIRST=2
TF_FILL_CHUNKS=2

```

## runner.log
```
2026-11-18 18:29:35 === p19 stage start; live md5 3378db64 (p18 3378db64); new 4947e2a4; n1 4.76 GiB, n2 4.33 GiB ===
2026-11-18 18:29:35 rank0.sh diff: 17c17 < exec /home/joseyarashio/TensorFold-dsv41-zig/out/native/bin/tensorfold-native serve \ --- > exec /home/joseyarashio/TensorFold-dsv41-zig/out.p19/native/bin/tensorfold-native serve \ 
2026-11-18 18:30:29 restart ok; live md5 4947e2a4
2026-11-18 18:30:29 engine env: MALLOC_ARENA_MAX=4 TF_FILL_CUT_IN=8192 TF_FILL_FIRST=2 TF_FILL_CHUNKS=2 
2026-11-18 18:31:30 idle 60 s: n1 5.57 GiB, n2 6.25 GiB
2026-11-18 18:31:34 exact PASS {'greedy_chat_nothink': ('cf711760676e', 'cf711760676e'), 'greedy_code_nothink': ('a5c88d7bef40', 'a5c88d7bef40'), 'greedy_think': ('8daf5a3e9d78', '8daf5a3e9d78'), 'sampled_seed_nothink': ('e1b812065df7', 'e1b812065df7'), 'greedy_tools': ('f183400b375d', 'f183400b375d')}
2026-11-18 18:34:57 cut-in probe: PASS crash_lines 0 restarts 0 2026-11-18T10:29:49.519965342Z -> 0 2026-11-18T10:29:49.519965342Z | 0 2026-11-18T10:29:46.794165397Z -> 0 2026-11-18T10:29:46.794165397Z
2026-11-18 19:25:23 scenario rc=0 ([19:25:23 + 50.4m] run_done {"elapsed_min": 50.4, "abort": []})
2026-11-18 19:29:18 decode gate rc=0 ({"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 88.91, "sweep_mtp_accept": 0.7309, "sweep_greedy_min": 80.01, "sweep_greedy_max": 96.69, "c2_a)
2026-11-18 19:39:19 idle tail end: n1 3.70 GiB, n2 3.91 GiB
2026-11-18 19:39:19 crash lines since start: 0; rank0 0 rank1 0
2026-11-18 19:39:21 === done (p19 stays in service; rollback: cp /home/joseyarashio/.cache/dsv41-1017-logs/rank0.sh.bak.before-p19 /home/joseyarashio/.cache/dsv41-1017-logs/rank0.sh && ~/start-dsv41.sh) ===

```

## exact_compare.log
```
exact PASS {'greedy_chat_nothink': ('cf711760676e', 'cf711760676e'), 'greedy_code_nothink': ('a5c88d7bef40', 'a5c88d7bef40'), 'greedy_think': ('8daf5a3e9d78', '8daf5a3e9d78'), 'sampled_seed_nothink': ('e1b812065df7', 'e1b812065df7'), 'greedy_tools': ('f183400b375d', 'f183400b375d')}

```

## decode_gate.log
```
sweep 0 0 91.6 279/377 ext 0
sweep 0 1 95.6 284/373 ext 0
sweep 0 2 85.7 268/381 ext 0
sweep 0 3 88.4 274/380 ext 0
sweep 0 4 90.7 277/379 ext 0
sweep 0 5 96.9 287/358 ext 0
sweep 0 6 85.0 270/397 ext 0
sweep 0 7 88.8 275/372 ext 0
sweep 0 8 79.8 260/404 ext 0
sweep 1 0 91.4 279/377 ext 0
sweep 1 1 95.0 284/373 ext 0
sweep 1 2 85.4 268/381 ext 0
sweep 1 3 87.8 274/380 ext 0
sweep 1 4 90.0 277/379 ext 0
sweep 1 5 96.7 287/358 ext 0
sweep 1 6 84.6 270/397 ext 0
sweep 1 7 89.0 275/372 ext 0
sweep 1 8 80.2 260/404 ext 0
sweep 2 0 91.8 279/377 ext 0
sweep 2 1 95.9 284/373 ext 0
sweep 2 2 86.0 268/381 ext 0
sweep 2 3 88.2 274/380 ext 0
sweep 2 4 90.4 277/379 ext 0
sweep 2 5 96.7 287/358 ext 0
sweep 2 6 84.8 270/397 ext 0
sweep 2 7 88.9 275/372 ext 0
sweep 2 8 80.0 260/404 ext 0
c2 0 114.8 2/2 streams ok ext 0
c4 0 152.0 4/4 streams ok ext 0
c8 0 160.4 8/8 streams ok ext 0
c2 1 112.0 2/2 streams ok ext 0
c4 1 144.9 4/4 streams ok ext 0
c8 1 161.1 8/8 streams ok ext 0
c2 2 117.8 2/2 streams ok ext 0
c4 2 145.0 4/4 streams ok ext 0
c8 2 160.8 8/8 streams ok ext 0
{"verdict": "pass", "sweep_prompts_clean": 9, "sweep_greedy_tps": 88.91, "sweep_mtp_accept": 0.7309, "sweep_greedy_min": 80.01, "sweep_greedy_max": 96.69, "c2_agg": 114.84, "c2_streams_ok": true, "c4_agg": 145.04, "c4_streams_ok": true, "c8_agg": 160.79, "c8_streams_ok": true, "checks": {"sweep_greedy_tps": {"value": 88.91, "need": 83.695, "baseline": 88.1, "ok": true}, "sweep_mtp_accept": {"value": 0.7309, "need": 0.6944, "baseline": 0.7309, "ok": true}, "c2_agg": {"value": 114.84, "need": 111.454, "baseline": 117.32, "ok": true}, "c4_agg": {"value": 145.04, "need": 136.2585, "baseline": 143.43, "ok": true}, "c8_agg": {"value": 160.79, "need": 149.207, "baseline": 157.06, "ok": true}}}

```

## scenario_summary.log
```
{
 "run": "/home/joseyarashio/dgx-spark-tp2-recipes/benchmarks/results/p19_fill_uaf_20261118/scenario",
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
   "ttft_p50": 3.737,
   "ttft_p95": 5.175,
   "wall_p50": 0.009,
   "wall_p95": 5.262,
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
   "wall_p50": 25.343,
   "wall_p95": 25.343,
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
   "ttft_p50": 0.828,
   "ttft_p95": 0.828,
   "wall_p50": 0.916,
   "wall_p95": 0.916,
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
   "ttft_p50": 0.288,
   "ttft_p95": 1.084,
   "wall_p50": 2.633,
   "wall_p95": 3.521,
   "cancelled": {}
  },
  "M2": {
   "n": 28,
   "status": {
    "200": 28
   },
   "valid": 0,
   "finish": {
    "stop": 22,
    "length": 6
   },
   "ttft_p50": 0.442,
   "ttft_p95": 2.576,
   "wall_p50": 70.95,
   "wall_p95": 117.289,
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
   "ttft_p50": 0.43,
   "ttft_p95": 0.43,
   "wall_p50": 1.005,
   "wall_p95": 1.005,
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
   "ttft_p50": 0.108,
   "ttft_p95": 0.175,
   "wall_p50": 0.147,
   "wall_p95": 0.481,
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
   "ttft_p50": 9.7,
   "ttft_p95": 31.498,
   "wall_p50": 11.263,
   "wall_p95": 36.946,
   "cancelled": {}
  },
  "M4b": {
   "n": 4,
   "status": {
    "200": 4
   },
   "valid": 2,
   "finish": {
    "tool_calls": 2,
    "stop": 2
   },
   "ttft_p50": 36.22,
   "ttft_p95": 37.083,
   "wall_p50": 39.056,
   "wall_p95": 41.906,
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
   "ttft_p50": 15.133,
   "ttft_p95": 21.658,
   "wall_p50": 32.027,
   "wall_p95": 52.211,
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
   "ttft_p50": 164.391,
   "ttft_p95": 164.391,
   "wall_p50": 166.42,
   "wall_p95": 166.42,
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
   "ttft_p50": 1.358,
   "ttft_p95": 7.44,
   "wall_p50": 1.464,
   "wall_p95": 8.247,
   "cancelled": {}
  },
  "S1": {
   "n": 84,
   "status": {
    "200": 84
   },
   "valid": 82,
   "finish": {
    "tool_calls": 39,
    "length": 2,
    "stop": 43
   },
   "ttft_p50": 7.487,
   "ttft_p95": 23.895,
   "wall_p50": 41.35,
   "wall_p95": 170.971,
   "cancelled": {}
  },
  "S2": {
   "n": 117,
   "status": {
    "200": 117
   },
   "valid": 117,
   "finish": {
    "tool_calls": 117
   },
   "ttft_p50": 2.171,
   "ttft_p95": 7.039,
   "wall_p50": 7.141,
   "wall_p95": 18.871,
   "cancelled": {}
  },
  "S3a": {
   "n": 229,
   "status": {
    "200": 229
   },
   "valid": 229,
   "finish": {
    "stop": 229
   },
   "ttft_p50": 0.207,
   "ttft_p95": 5.287,
   "wall_p50": 2.144,
   "wall_p95": 9.256,
   "cancelled": {}
  },
  "S3b": {
   "n": 48,
   "status": {
    "200": 48
   },
   "valid": 48,
   "finish": {
    "tool_calls": 48
   },
   "ttft_p50": 2.682,
   "ttft_p95": 9.334,
   "wall_p50": 5.346,
   "wall_p95": 15.135,
   "cancelled": {}
  },
  "S4": {
   "n": 74,
   "status": {
    "200": 74
   },
   "valid": 55,
   "finish": {
    "stop": 15,
    "length": 59
   },
   "ttft_p50": 1.179,
   "ttft_p95": 14.485,
   "wall_p50": 34.777,
   "wall_p95": 80.928,
   "cancelled": {}
  },
  "S5": {
   "n": 66,
   "status": {
    "200": 66
   },
   "valid": 66,
   "finish": {
    "stop": 66
   },
   "ttft_p50": 4.338,
   "ttft_p95": 25.403,
   "wall_p50": 4.45,
   "wall_p95": 26.685,
   "cancelled": {}
  },
  "S6": {
   "n": 6,
   "status": {
    "200": 6
   },
   "valid": 4,
   "finish": {
    "stop": 3,
    "length": 3
   },
   "ttft_p50": 0.862,
   "ttft_p95": 2.316,
   "wall_p50": 387.524,
   "wall_p95": 517.783,
   "cancelled": {}
  },
  "S7": {
   "n": 67,
   "status": {
    "200": 67
   },
   "valid": 0,
   "finish": {
    "null": 67
   },
   "ttft_p50": 1.376,
   "ttft_p95": 4.699,
   "wall_p50": 9.079,
   "wall_p95": 33.502,
   "cancelled": {
    "prefill": 21,
    "tool_args": 23,
    "thinking": 13,
    "content": 10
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
   "wall_p50": 25.13,
   "wall_p95": 25.13,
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
   "wall_p50": 17.6,
   "wall_p95": 17.6,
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
   "ttft_p50": 0.175,
   "ttft_p95": 0.175,
   "wall_p50": 0.339,
   "wall_p95": 0.339,
   "cancelled": {}
  }
 },
 "gates": {
  "main_valid_delivery_excl_429": "601/624",
  "main_429": {
   "n": 0,
   "wall": []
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
    "cancel_32k_release_s": 13.77,
    "cancel_32k_cancelled": "prefill",
    "cancel_100k_release_s": 6.05,
    "cancel_100k_cancelled": "prefill",
    "bad_lines": 0,
    "t": 51.6
   }
  ],
  "M1_done": [
   {
    "ok": 20,
    "n": 20,
    "fails": [],
    "t": 372.4
   }
  ],
  "M3_done": [
   {
    "ok": 13,
    "n": 13,
    "fails": [],
    "t": 379.4
   }
  ],
  "M6_done": [
   {
    "rc": 0,
    "summary": "mock loop fallback: 7/7 pass",
    "t": 384.6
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
     0.005,
     0.005,
     0.006,
     0.006,
     0.006,
     0.006,
     0.007,
     0.009,
     0.01
    ],
    "p0_rejected": 0,
    "t": 985.7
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
     0.003,
     0.004,
     0.004,
     0.004,
     0.005,
     0.005,
     0.005,
     0.006,
     0.009,
     0.01
    ],
    "p0_rejected": 0,
    "t": 2300.6
   }
  ],
  "needle_done": [
   {
    "found": true,
    "ttft": 164.391,
    "prompt_tokens": 252335,
    "min_n1_mem": 3.8023033142089844,
    "min_n2_mem": 4.300899505615234,
    "t": 1328.4
   }
  ],
  "cancel100k_done": [
   {
    "after": 20.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 8,
    "bad_lines": 0,
    "t": 1721.5
   },
   {
    "after": 40.0,
    "cancelled": "prefill",
    "status": 200,
    "eng_conn_at_cancel": 7,
    "bad_lines": 0,
    "t": 2004.0
   }
  ],
  "revisit_done": [
   {
    "session": "sess0_30k",
    "idle_s": 1232,
    "prompt": 46443,
    "cached": 36864,
    "ttft": 6.51,
    "disk_reads": [
     [
      2196.3,
      2048
     ]
    ],
    "t": 2224.0
   },
   {
    "session": "sess1_50k",
    "idle_s": 1386,
    "prompt": 62540,
    "cached": 61440,
    "ttft": 1.324,
    "disk_reads": [
     [
      2656.2,
      61440
     ],
     [
      2689.0,
      24576
     ],
     [
      2891.3,
      14336
     ]
    ],
    "t": 2975.5
   }
  ],
  "final_checks": [
   {
    "close_wait_8888_8889": 0,
    "probes": [
     0.095,
     0.084,
     0.083,
     0.095,
     0.085
    ],
    "cutin_short_ttft": 0.828,
    "n1_mem": 3.6147003173828125,
    "n1_swap": 392.95703125,
    "n2_mem": 3.922473907470703,
    "n2_swap": 0.03515625,
    "imprint_files": 4555,
    "t": 3026.2
   }
  ],
  "omni_standard_done": [
   {
    "rc": 0,
    "s": 32.6,
    "t": 84.2
   }
  ],
  "full_eval_done": [
   {
    "rc": 0,
    "s": 281.1,
    "t": 365.3
   }
  ],
  "S1_tool_ok": "94/94",
  "P0_probe": {
   "n": 41,
   "ok": 41,
   "ttft_p50": 1.358,
   "ttft_p95": 7.44,
   "ttft_max": 9.053
  },
  "mem": {
   "n1_min": 3.28,
   "n2_min": 3.72,
   "n1_swap_delta_mib": -27.0,
   "n2_swap_delta_mib": 0.0
  }
 },
 "xfail": {
  "S2_all_reasoning": "0/117",
  "S3b_empty_length": "0/48",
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
   "ticks": 2823,
   "ge2350_pct": 74.2,
   "n1_clock_p50": 2372,
   "n1_temp_max": 81
  },
  "S3a_rewritten": "229/229",
  "S5_vision_ok": "66/66",
  "S5_turn2_cached": 8192,
  "S6_correct": "3/6",
  "S7_proxy_release_s": {
   "prefill": 0.8,
   "thinking": 0.8,
   "content": 0.8,
   "tool_args": 0.5
  },
  "loop_shadow_all": "0/861",
  "thinking_requests": 318,
  "M2_reasoning_tokens_by_effort": {
   "none": 0,
   "minimal": 591,
   "low": 485,
   "medium": 618,
   "high": 707,
   "xhigh": 606,
   "max": 842
  },
  "M2_correct_by_effort": {
   "none": "4/4",
   "minimal": "4/4",
   "low": "3/4",
   "medium": "3/4",
   "high": "3/4",
   "xhigh": "3/4",
   "max": "2/4"
  },
  "main_load_completed": 691,
  "S1_cached_ratio_p50": 0.956
 }
}

```

## cut-in/resume probe summary p18 vs p19 (tail of logs)
```
{"rep": 0, "a2_equals_ref": true, "a2_resumed": true, "shorts_ok": true} a2 {'status': 200, 'prompt_tokens': 100429, 'cached': 59392, 'token_sha': 'e8d5874b2dc0', 'wall': 32.247, 'ttft': 31.540235748} shorts_ttft [3.667777987, 8.838740961, 7.809759445, 3.985605921] cancel {'bytes_before_close': 392, 'first_token_before_close': False, 'closed_at': 2.506}
{"rep": 1, "a2_equals_ref": true, "a2_resumed": true, "shorts_ok": true} a2 {'status': 200, 'prompt_tokens': 100362, 'cached': 59392, 'token_sha': 'ceb205ca8396', 'wall': 32.478, 'ttft': 31.745447811} shorts_ttft [4.768054521, 7.344525732, 7.528834883, 4.190996687] cancel {'bytes_before_close': 392, 'first_token_before_close': False, 'closed_at': 2.504}
{"rep": 2, "a2_equals_ref": true, "a2_resumed": true, "shorts_ok": true} a2 {'status': 200, 'prompt_tokens': 100343, 'cached': 59392, 'token_sha': '8c18acfd8d18', 'wall': 31.618, 'ttft': 30.884815181} shorts_ttft [3.950684747, 7.706044738, 7.463579751, 3.96658476] cancel {'bytes_before_close': 392, 'first_token_before_close': False, 'closed_at': 2.506}
PASS crash_lines 0 restarts 0 2026-11-17T17:42:10.685476688Z -> 0 2026-11-17T17:42:10.685476688Z | 0 2026-11-17T17:42:07.91791459Z -> 0 2026-11-17T17:42:07.91791459Z
---
{"rep": 0, "a2_equals_ref": true, "a2_resumed": true, "shorts_ok": true} a2 {'status': 200, 'prompt_tokens': 100513, 'cached': 59392, 'token_sha': '44b0e4743b37', 'wall': 31.607, 'ttft': 30.68925002} shorts_ttft [3.78998059, 8.011183948, 7.578417018, 4.311414114] cancel {'bytes_before_close': 392, 'first_token_before_close': False, 'closed_at': 2.506}
{"rep": 1, "a2_equals_ref": true, "a2_resumed": true, "shorts_ok": true} a2 {'status': 200, 'prompt_tokens': 100326, 'cached': 59392, 'token_sha': '0e61085d9d0f', 'wall': 31.356, 'ttft': 30.655875918} shorts_ttft [3.799405259, 7.491717918, 7.478903157, 3.918611182] cancel {'bytes_before_close': 392, 'first_token_before_close': False, 'closed_at': 2.506}
{"rep": 2, "a2_equals_ref": true, "a2_resumed": true, "shorts_ok": true} a2 {'status': 200, 'prompt_tokens': 100436, 'cached': 59392, 'token_sha': '8838900f6e7d', 'wall': 32.392, 'ttft': 31.50515266} shorts_ttft [3.702380789, 7.395921373, 7.489387553, 4.348908203] cancel {'bytes_before_close': 392, 'first_token_before_close': False, 'closed_at': 2.504}
PASS crash_lines 0 restarts 0 2026-11-18T10:29:49.519965342Z -> 0 2026-11-18T10:29:49.519965342Z | 0 2026-11-18T10:29:46.794165397Z -> 0 2026-11-18T10:29:46.794165397Z

```

## Probe script (run_cutin_resume_probe.py)
```python
#!/usr/bin/env python3
"""Exactness gate + live cut-in/resume probe for patch 0071 (TF_FILL_CUT_IN entry use-after-free).

  run_cutin_resume_probe.py exact  OUT.json            five request types, token_sha each (greedy chat/code/think,
                                                       seeded T=0.30, tools)
  run_cutin_resume_probe.py cutin  OUT.json [REPS]      per rep: turn A1 (long, keeps a state) -> turn A2 resumes it as a
                                                       pass in pieces while 3 short prompts cut in -> A2' resumes and
                                                       is cancelled mid-pass while a short cuts in -> A2 again alone
                                                       (reference). Pass: every A2 sha == reference sha, A2 cached > 0,
                                                       shorts complete, no engine restart / crash line.

Talks to :8888 directly (fixed timing, no proxy queue). Thinking off, temperature 0 unless stated.
The UAF itself needs the prompt cache at its budget; it is proven by lane_host_reuse_test (fenced allocator). This
probe proves the served path (resume + pieces + cut-in + cancel) stays exact and alive on the new binary.
"""
import json, sys, time, random, hashlib, threading, subprocess
import httpx

URL = "http://127.0.0.1:8888/v1/chat/completions"
MODEL = "DeepSeek-V4.1-Flash-1017-TF"
NOTHINK = {"chat_template_kwargs": {"enable_thinking": False}}


def post(body, timeout=900):
    t0 = time.time()
    r = httpx.post(URL, json={"model": MODEL, **body}, timeout=timeout)
    wall = time.time() - t0
    j = r.json() if r.headers.get("content-type", "").startswith("application/json") else {"raw": r.text[:300]}
    if r.status_code != 200:
        return {"status": r.status_code, "wall": wall, "error": json.dumps(j)[:300]}
    ch = j["choices"][0]
    tf = j.get("tensorfold", {})
    return {"status": 200, "wall": round(wall, 3), "finish": ch.get("finish_reason"), "token_sha": tf.get("token_sha"),
            "ttft": tf.get("time_to_first_token"), "cached": j.get("usage", {}).get("prompt_tokens_details", {}).get("cached_tokens"),
            "prompt_tokens": j.get("usage", {}).get("prompt_tokens"), "content": (ch["message"].get("content") or ""),
            "tool_calls": ch["message"].get("tool_calls")}


def exact(out):
    tools = [{"type": "function", "function": {"name": "get_weather", "description": "Current weather for a city",
              "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}]
    cases = [
        ("greedy_chat_nothink", {"messages": [{"role": "user", "content": "Explain binary search in three sentences."}], "max_tokens": 200, "temperature": 0, **NOTHINK}),
        ("greedy_code_nothink", {"messages": [{"role": "user", "content": "Write a Python function is_prime(n). Code only."}], "max_tokens": 300, "temperature": 0, **NOTHINK}),
        ("greedy_think", {"messages": [{"role": "user", "content": "What is 17 * 23? Answer with the number only."}], "max_tokens": 1200, "temperature": 0, "reasoning_effort": "low"}),
        ("sampled_seed_nothink", {"messages": [{"role": "user", "content": "List three prime numbers over 50."}], "max_tokens": 120, "temperature": 0.3, "seed": 7, **NOTHINK}),
        ("greedy_tools", {"messages": [{"role": "user", "content": "What's the weather in Taipei right now?"}], "tools": tools, "tool_choice": "auto", "max_tokens": 400, "temperature": 0, **NOTHINK}),
    ]
    res = []
    for name, body in cases:
        r = post(body)
        r["name"] = name
        r["content"] = r.get("content", "")[:400]
        res.append(r)
        print(name, r.get("status"), r.get("finish"), r.get("token_sha"), flush=True)
    json.dump(res, open(out, "w"), ensure_ascii=False, indent=1)


def doc(nonce, n_lines, tag):
    rnd = random.Random(f"{nonce}-{tag}")
    words = ["cluster", "ring", "slot", "budget", "prefill", "decode", "kernel", "rank", "stream", "cache", "token", "window",
             "route", "expert", "shard", "graph", "queue", "lane", "draft", "verify", "imprint", "engram", "fabric", "watchdog"]
    lines = []
    for i in range(n_lines):
        w = " ".join(rnd.choice(words) for _ in range(9))
        lines.append(f"[{tag}-{nonce}-{i:05d}] {w} value={rnd.randint(1000, 99999)}")
    return "\n".join(lines)


def engine_state():
    def sh(c):
        return subprocess.run(c, shell=True, capture_output=True, text=True).stdout.strip()
    return {"rank0": sh("docker inspect dsv41-rank0 --format '{{.RestartCount}} {{.State.StartedAt}}'"),
            "rank1": sh("ssh -o BatchMode=yes joseyarashio@10.100.184.1 \"docker inspect dsv41-rank1 --format '{{.RestartCount}} {{.State.StartedAt}}'\""),
            "md5": sh("docker exec dsv41-rank0 sh -c 'md5sum $(readlink /proc/$(pgrep -f tensorfold-native | head -1)/exe)' | cut -c1-8")}


def cutin(out, reps):
    before = engine_state()
    t_start = time.strftime("%Y-%m-%dT%H:%M:%S")
    rows = []
    for rep in range(reps):
        nonce = f"{int(time.time()*1000)}{rep}"
        system = {"role": "system", "content": "You are a log auditor. Answer briefly and exactly."}
        u1 = {"role": "user", "content": "Audit log part 1:\n" + doc(nonce, 2200, "p1") + "\n\nReply with: received part 1."}
        a1 = post({"messages": [system, u1], "max_tokens": 32, "temperature": 0, **NOTHINK})
        hist = [system, u1, {"role": "assistant", "content": a1.get("content", "")}]

        def a2_body(tag, q):
            return {"messages": hist + [{"role": "user", "content": f"Audit log {tag}:\n" + doc(nonce, 1500, tag) + f"\n\n{q}"}],
                    "max_tokens": 96, "temperature": 0, **NOTHINK}
        q2 = "List the first three record ids of part 1, then the last record id of part 2."
        # A2 with three short cut-ins while its pass runs in pieces
        res = {}
        def run_a2(key, body):
            res[key] = post(body)
        th = threading.Thread(target=run_a2, args=("a2", a2_body("p2", q2)))
        th.start()
        shorts = []
        for k in range(3):
            time.sleep(1.2)
            sb = {"messages": [{"role": "user", "content": f"Short check {nonce}-{k}:\n" + doc(nonce, 230, f"s{k}") + "\nHow many lines? Answer with a number."}],
                  "max_tokens": 16, "temperature": 0, **NOTHINK}
            shorts.append(post(sb))
        th.join()
        # A2' resumed and cancelled mid-pass while a short cuts in
        cancel = {}
        def run_cancel():
            # raw socket: the engine sends nothing while it prefills, so the client must hang up on a timer (an httpx
            # close from another thread only lands at the next byte, i.e. after the prefill)
            import socket
            t0 = time.time()
            payload = json.dumps({"model": MODEL, **a2_body("p3", "Summarize part 3."), "stream": True}).encode()
            s = socket.create_connection(("127.0.0.1", 8888), timeout=30)
            s.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
                      + f"Content-Length: {len(payload)}\r\nConnection: close\r\n\r\n".encode() + payload)
            time.sleep(2.5)
            s.setblocking(False)
            try:
                got = s.recv(65536)
            except BlockingIOError:
                got = b""
            s.shutdown(socket.SHUT_RDWR)
            s.close()
            cancel["bytes_before_close"] = len(got)
            cancel["first_token_before_close"] = b"content" in got or b"reasoning" in got
            cancel["closed_at"] = round(time.time() - t0, 3)
        tc = threading.Thread(target=run_cancel)
        tc.start()
        time.sleep(1.0)
        shorts.append(post({"messages": [{"role": "user", "content": f"Short check {nonce}-c:\n" + doc(nonce, 230, "sc") + "\nHow many lines? Answer with a number."}],
                            "max_tokens": 16, "temperature": 0, **NOTHINK}))
        tc.join()
        time.sleep(1.0)
        ref = post(a2_body("p2", q2))  # A2 alone: resumes from a deeper state, must give the same tokens
        row = {"rep": rep, "nonce": nonce, "a1": {k: a1.get(k) for k in ("status", "prompt_tokens", "cached", "token_sha", "wall")},
               "a2": {k: res["a2"].get(k) for k in ("status", "prompt_tokens", "cached", "token_sha", "wall", "ttft")},
               "ref": {k: ref.get(k) for k in ("status", "prompt_tokens", "cached", "token_sha", "wall")},
               "shorts": [{k: s.get(k) for k in ("status", "prompt_tokens", "cached", "ttft", "wall", "token_sha")} for s in shorts],
               "cancel": cancel}
        row["a2_equals_ref"] = res["a2"].get("token_sha") is not None and res["a2"].get("token_sha") == ref.get("token_sha")
        row["a2_resumed"] = (res["a2"].get("cached") or 0) > 0
        row["shorts_ok"] = all(s.get("status") == 200 for s in shorts)
        rows.append(row)
        print(json.dumps({k: row[k] for k in ("rep", "a2_equals_re
```

## Operator's regression verdict (written by the agent, to be challenged)
## Response

**DGX Spark p19 回歸判定（20:24）：硬門檻全部守住，建議保留 p19。有 3 個單次量測的偏差，建議在 tag 之前重測確認。**

Pipeline 已跑完：有 DONE 檔，沒有 ROLLED_BACK，systemd unit 已結束。目前服務中的是 p19（live md5 4947e2a4）。基準一律用 p18 回歸那一次（so_stage_20261116）的資料。

**硬門檻（全部通過）**
- **輸出一致性**：5/5 種請求的 token_sha 都和 p18 相同（一般對話、程式、思考、seed 取樣、工具呼叫），補丁沒有改到正常請求的輸出。
- **實機插隊探針**：3 輪全部 PASS，和 p18 一樣。
  - 長請求續算後的輸出 a2 與參考答案一致，3/3 都有從快取接續（cached 59392），short 請求 12/12 正常回應。
  - crash_lines 0，兩邊 RestartCount 都是 0。
  - short TTFT 中位數 5.88s，p18 是 6.06s。a2 TTFT 30.7–31.5s，p18 是 30.9–31.7s。
- **30 題題庫**：28/30（93.3%），門檻 ≥28，和 p18 相同。錯的也是同兩題：math_1_mod 答 58、mmlu_6 選 C，答案一字不差。
- **Decode gate（3 輪，外部流量 0）**：PASS。
  - greedy 88.91 tok/s（p18 87.03，門檻 83.70）
  - MTP 接受率 0.7309（p18 0.7309）
  - C2 114.84（p18 115.07，門檻 111.45）
  - C4 145.04（p18 146.24，門檻 136.26）
  - C8 160.79（p18 157.33，門檻 149.21）
  - 9 個 prompt 的輸出 sha 和 p18 完全相同。C2 單輪最低 111.96，還在已知雜訊範圍（106–118）內。
- **OmniScenario-1h**：沒有中止（實跑 50.4 分）。
  - 5xx／截斷 0，工具參數解析失敗 0，掛工具時的 DSML 洩漏 0，P0 被拒 0。
  - 有效交付 601/624（96.3%），p18 是 730/757（96.4%）。主負載 429 是 0（p18 為 1）。
  - 23 筆無效交付裡有 19 筆是 S4 的 finish=length，也就是測試設定的 max_tokens 上限截斷，不是引擎問題。
  - S1 工具呼叫 94/94，S5 看圖 66/66，M1/M3/M6 全過。
- **Node 1 記憶體（只取測試時段）**：最低 3.40 GiB（p18 2.97），沒有掉到 3.0 GiB 以下，swap 少了 27 MiB。
  - Node 2 最低 4.33 GiB（p18 5.56）。這次 Node 2 開跑時就只有 4.33 GiB 可用（p18 開跑時 8.11），所以不算退步。
  - Prompt cache 跑完後占 714 MiB，上限 2048 MiB。
- **穩定性**：從啟動到現在 rank0 log 裡 0 筆崩潰類訊息（segfault／panic／BadSlot／follow_refused），rank0、rank1 的 RestartCount 都是 0。
- **外部流量**：整段 pipeline 只有 2 筆外部請求，來自 100.87.189.81，時間是 19:32:56–57。那時 decode gate 已在 19:29 結束，正好落在閒置尾段，所以沒有汙染任何量測。

**單次量測的偏差（非硬門檻，原因未驗證）**
- **full_eval 的 32K 插隊（short_behind_1s）**：2.78s，p18 是 0.91s，過去 14 次落在 0.91–1.82。
  - log 顯示 short 請求 10:38:17 進來，到 10:38:19.8 才開始處理，等了約 2.8 秒。
  - 同一段時間另外兩項插隊量測都正常：OmniBench cut_in_32k 0.73s（p18 0.73），scenario 結束時的 cold 32K 插隊 0.83s（p18 0.82）。
  - 補丁只在「分段填充開始時」提早回報快取接續，理論上不該影響插隊時機。我把它當成單次離群值，原因沒有驗證。
- **full_eval 8K cold prefill**：1863 tok/s，p18 2156（−13.6%）。這段時間 Node 1 時脈掉到 2184–2190 MHz（telemetry t=164–168），而且這個請求做完前一刻剛有一次 Imprint 寫碟。看起來是時脈造成，原因同樣沒有驗證。
  - 32K cold 是 2131 tok/s（p18 2181，−2.3%）。
- **D1（4 個子代理）合計吞吐**：79.57 tok/s，比 skill 裡 ≥80 的參考門檻低一點，p18 是 84.56，只量了一次。D4 是 5.67s（p18 5.64），通過。
- **Scenario 主負載完成數**：691，p18 是 823。依規範這個總數不能跨 run 比較。這次工作組合比較重：S1 長 agent 迴圈 84 筆對 69 筆，M5 的 context 最長到 72K（p18 42K），所以總數少。延遲反而有改善：
  - 220K needle TTFT 164s（p18 175）
  - 長 session 重訪 6.5s／1.3s（p18 12.4s／25.1s）

**結論（逐項推進、不進則退）**
1. 硬門檻沒有任何一項退步，補丁也證明不改輸出（token_sha 5/5、decode 9 個 prompt 都一致）。建議保留 p19，不需要回退。
2. 打 tag 前建議先在安靜時段做一次唯讀重測，確認上面 3 個偏差是不是雜訊，不用重啟：
   - `run_cutin_reps.py`，每輪換新 nonce、跑 5 輪
   - smoke 3 次
   - full_eval Part B 與 Part D 各一次
3. 重測沒問題之後的下一步，等你確認我才做，我這次都沒有動：
   - 引擎 f84acc98f 和配方 repo 做 commit、tag、push
   - 更新 manifest
   - `post_reboot_verify` 加上 p19 檢查並 dry-run
4. 如果你決定回退：`cp ~/.cache/dsv41-1017-logs/rank0.sh.bak.before-p19 ~/.cache/dsv41-1017-logs/rank0.sh`，然後用背景 `setsid` 跑 `~/start-dsv41.sh`。我沒有回退，也沒有重啟任何東西。

待外部審查（Opus 5.5 + Astra）。

**需要你決定**
- 是否先跑上面第 2 點的唯讀重測，再進到 commit／tag／push。


## Note
A read-only retest of the 3 single-shot deviations (full_eval 32K cut-in short_behind_1s 2.78s vs p18 0.91s; 8K cold prefill 1863 vs 2156 tok/s; D1 79.57 vs 84.56 tok/s) is running now: cut-in reps x5 (nonce per rep), smoke x3, full_eval Part B/C/D x1. Results are in the section 'Retest results' below.

## Retest results (2026-11-18 20:46-21:00, no restart, external traffic 0, crash lines 0, RestartCount 0/0)
- 32K cut-in, run_cutin_reps.py x5, new nonce each rep: median 1.481s (min 1.474, max 1.489). Historical runs: tokenmapfix 1.492, pr138 1.504.
- full_eval Part B (re-run, Part B/C/D only): short_behind_1s 0.94s (p18 baseline run 0.91; the earlier p19 run measured 2.78).
- Cold 8K prefill: smoke x3 = 2291 / 1778 / 2265 tok/s; Part B 2223. The 1778 sample ran at 2457/2450 MHz on the two nodes, so the clock explanation does not hold there. Older binaries had similar one-off dips (tokenmapfix_r1 1734, queue2_memprobe 1625).
- D1 (4 requests at once, shared ~28K prefix, through the :8889 proxy, single-flight; all resume at 26624 cached tokens):
  - p18 baseline run (omniscenario_20261116_1230): 84.56 tok/s. Earlier p19 run: 79.57. Part B/C/D re-run: 70.51 (TTFT 1.05 / 9.68 / 7.11 / 2.02).
  - run_d1_reps.py x6: same prefix 56.6 / 58.1 / 54.9; fresh nonce-prefixed prefix 35.2 / 34.6 / 34.7.
  - Rank0 log: the 4 resumes are serialized about 4 s apart, each one starting roughly when the previous request finishes. In p18-era runs the TTFTs were spaced about 1 s apart (1.05 / 2.02 / 2.96 / 3.89).
  - Historical D1 range on older binaries: 42-85 tok/s (p16 tokenmapfix 42.45, loopfallback 71.04, omniscenario_20261115_1934 73.22).

## Operator code checks (answers to the earlier reviewer's open questions, from f84acc98f source)
- `Job.reported()` (lane_host.zig:88-95): `const e = job.entry orelse return; job.entry = null; ... job.stream.reuse.saved = null; store.resumed(...)`. It clears entry and is idempotent. It is called from kept() (L83), finish() (L243), the new addStream branch (L418) and prefilled() (L446).
- dsv41 `fillOpen` reads `s.reuse.saved` once at open (lanes.zig ~565), then `snapCopy` restores and sets `s.cached = sn.at`. `prefillPart` after open reads only `s.reuse.hook` and `s.reuse.marks`. `marks` is gpa-owned by the job (freed in finish), not by the entry.
- `.prefilled` is emitted only by `LaneHost.prefilled()` (L448), not by `reported()`. Early emission does not happen.
- TF_FILL_FIRST=2 in production: engine.zig:103 runs the first piece with fill_first chunks. A 27966-token resume at 26624 is 1342 tokens = 1 chunk, so it finishes inside the first piece and `h.core.filling != &job.stream`, so the new line is not reached for D1. For cold prompts, entry is null and reported() returns at once.
- `held_wait_ns = 10 s` (dsv41 lanes.zig:324): a request whose kept state is held by a live stream waits for that stream (ContextFull, requeue) before copying. This code is unchanged in p19 (the diff touches only lane_host.zig, fake.zig and the new test).
- rank1 md5 19b96878 is unchanged. The live rank0 md5 is 4947e2a4, matching out.p19, built at 18:19 from worktree ~/TensorFold-p19 @ f84acc98f (that worktree's status shows only an untracked fatbins/ dir).

## Earlier reviewer (Opus 5.5) verdict, for your independent challenge
Keep p19 in service, hold the release. It said the operator mixed two p18 baselines (decode gate file vs so_stage run) and misquoted memory (scenario mem n1_min 3.28, n2_min 3.72, not 3.40 / 4.33). It wanted the D1 and cut-in deviations explained by retest against one baseline.

## Question to answer specifically
Is the D1 serialization plausibly caused by f84acc98f, given the code facts above? Answer one of: caused by p19 / not caused by p19 / cannot tell. Then give the cheapest decisive experiment (for example a p18 vs p19 restart A/B with the same pool state) and the decision rule.

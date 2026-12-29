# Operator position (to be challenged)
1. The burst2 hard-gate failures (~14% of runs) are a proxy admission bug, not an engine or driver effect: P0 and P1 share
   the 2 reserved queue spots, and a full queue fast-fails P0 like any other priority.
2. Queue preemption on P0 arrival (evict newest lowest-priority waiter, never a P0) is the smallest change that makes
   "P0 is never rejected while a non-P0 waits in the queue" true. Alternatives considered and rejected: (a) reserve spots
   for P0 only (K=2 for P0) — shrinks P1 queue room and still fails when >K P0 arrive; (b) larger queue_buffer — moves
   the limit, does not change the rule, and longer queues raise 25 s timeout 429s; (c) evicting a running request — kills
   paid-for prefill, not acceptable.
3. Victim choice (highest raw priority number, newest enqueue first) minimises lost waiting time, and ignores the aging /
   warm-cache effective priority on purpose: raw priority is the client's declared intent.
4. Cost is bounded: at most one non-P0 waiter per P0 that meets a full queue; the victim gets the same 429 it would have
   got by arriving a moment later. In production external P0 never met a full queue, so expected real-traffic cost is ~0.
5. The stage plan (proxy-only restart, offline checks, 3 burst2 main-only runs, one no-restart full regression,
   automatic restore on any hard gate) is enough to decide keep/revert; the benefit is gate stability, not a client SLA.


# Dossier: proxy P0 queue preemption

## 1. Predeclared gates (to be committed before the stage run)
# Proxy P0 queue preemption — predeclared gates (2026-12-29, committed before the stage run)

## Candidate
- Served proxy: `~/spark-fastfail-proxy/proxy.py` sha256 `6003532d…` (control).
- Candidate: `results/p0_preempt_offline_20261229/new/proxy.py` (diff `candidate.diff`, ~40 lines). When the queue is full
  (`len(waiting_queue) >= queue_max`) and an arriving request is P0, the newest waiter with the highest raw priority
  number (P2 before P1; P0 never) is removed, gets an immediate 429 `preempted_by_p0`, and the P0 takes the spot.
  Everything else is unchanged. Off switch: `SPARK_PROXY_P0_PREEMPT=0`.
- Offline evidence (commit 4d87bf0): mock burst2 replay, 30 trials per arm. Production order: P0 rejected in 4/30 trials
  old vs 0/30 new; shuffled order 29/30 vs 0/30. Cost: the queued main-load P2 was rejected in 10/30 (prod order) and
  26/30 (shuffled) trials instead of being served later. P0-only queue and no-P0 burst identical across arms.

## Stage runner (`run_p0preempt_stage.sh`, one systemd-run unit, engine never restarted)
1. Back up the live proxy (`proxy.py.bak.before-p0preempt`), wait for a 30 s quiet window, install the candidate,
   `py_compile`, restart `spark-fastfail-proxy` (~0.5 s), check `/health` and the live sha = candidate.
2. Offline proxy checks on the installed file: `test_proxy_thinking_switch.py`, `run_loop_fallback_mock.py`,
   `run_p0_preempt_mock.py` (prod order, 10 trials).
3. burst2 retest: 3 × OmniScenario main-only ML 20 (`SCN_MAIN_ONLY=1 SCN_ML_MIN=20 SCN_FP=1`), seeds 20261232/33/34.
4. Full regression, no engine restart: OmniScenario-1h (front block + 30-q bank + thinking matrix + main load, S8 on)
   → summary → decode gate reps 3 → 10 min idle tail → crash/restart/OOM/Xid counts; compare vs
   `k1028_upgrade_20261229_1212/fullreg` (same kernel/driver/engine, control proxy).
5. Any hard-gate failure, crash of a step, or ABORT → restore `proxy.py.bak.before-p0preempt`, restart the proxy, check
   live sha = 6003532d. All gates pass → the candidate stays serving (no commit/tag until Johnny approves).

## Hard gates (all must pass to keep the candidate serving)
- G1 offline checks in step 2 all exit 0; the mock gives P0 rejected 0 in every trial.
- G2 burst1 and burst2 `p0_rejected == 0` in all 4 scenario runs (3 main-only + full regression). A run whose burst2
  did not fire is UNVERIFIED and blocks.
- G3 every `preempted_by_p0` audit row in the stage window lies within 10 s after a `burst1_start`/`burst2_start` event
  of one of the runs (preemption must only fire where a P0 meets a full queue). Any other row is reported with its
  timestamp and fails the gate unless an external P0 caused it (then reported, not failed).
- G4 full-regression gates as in the k1028 run: bank ≥ 28/30; decode gate `verdict == pass` (or exit 2 = inconclusive,
  rerun once); S1 tool ok 100%; S5 vision 100%; S8 wrong 0; S4 DSML 0; `dsml_leak_tools_active` 0; engine_failures 0;
  scenario ABORT none; crash/restart/OOM/Xid 0 on both nodes.
- G5 live proxy sha at the end equals the candidate (or 6003532d after a restore) and `/health` 200.

## Reported, not gated (n = 1 per arm; stated before the run)
- Main-load 429 count and `main_valid_excl_429` vs the k1028 full regression, split by reject reason; the number of
  `preempted_by_p0` rows by priority. Expected cost: about one main-load P2 per burst2 that meets a full queue.
- P0 probe TTFT p50/p95, S1/S2/S3a TTFT p50, MemAvailable minima, clock share — all vs k1028, single run each.
- Production meaning, stated honestly: in 91,295 audit rows to date, 0 of 3,378 external P0 requests were rejected; all
  18 P0 rejects came from local test harnesses. The change mainly removes the random burst2 gate failure (~15% per run);
  benefit for real external clients is not measured.

## 2. Candidate diff vs served proxy 6003532d
```diff
--- old/proxy.py	2026-12-29 15:45:35.902068912 +0800
+++ new/proxy.py	2026-12-29 15:46:54.907001023 +0800
@@ -53,6 +53,7 @@
 # error.code=reasoning_loop) instead of forcing the think block closed (which makes DeepSeek call read_file under
 # long context + tools). The proxy then re-sends the same request once at LOOP_FALLBACK_EFFORT (default "none",
 # thinking off) inside the same slot and splices that answer into the client's stream / reply.
+P0_PREEMPT_ENABLED = os.environ.get("SPARK_PROXY_P0_PREEMPT", "1") == "1"
 LOOP_FALLBACK_ENABLED = os.environ.get("SPARK_PROXY_LOOP_FALLBACK", "1") == "1"
 LOOP_FALLBACK_EFFORT = os.environ.get("SPARK_PROXY_LOOP_FALLBACK_EFFORT", "none")
 
@@ -401,6 +402,7 @@
         self.prefix_key = prefix_key
         self.est_tokens = est_tokens
         self.promoted = False
+        self.preempted = False  # set when a P0 arriving at a full queue takes this waiter's spot
         self.extended = False
         self.deadline = 0.0
         self.enqueued_at = time.monotonic()
@@ -748,6 +750,30 @@
         await asyncio.sleep(state["poll_interval_seconds"])
 
 
+def _preempt_for_p0_locked() -> bool:
+    """Free one queue spot for an arriving P0 when the queue is full.
+    Victim: the waiter with the highest (least urgent) raw priority, newest first, so the request that has
+    waited least loses its spot. P0 waiters are never taken. Queue size comes from config (scale-free)."""
+    cands = [w for w in waiting_queue if w.priority > 0 and not w.promoted]
+    if not cands:
+        return False
+    victim = max(cands, key=lambda w: (w.priority, w.enqueued_at))
+    idx = waiting_queue.index(victim)
+    del waiting_queue[idx]
+    victim.preempted = True
+    victim.event.set()
+    for i in range(idx, len(waiting_queue)):
+        w = waiting_queue[i]
+        if w.pos != i:
+            w.pos = i
+            w.extended = False
+            w.event.set()
+    state["waiting_in_queue"] = len(waiting_queue)
+    state["p0_preemptions"] = state.get("p0_preemptions", 0) + 1
+    logger.info(f"P0 preemption: took queue spot of prio={victim.priority} waiter (was pos {idx+1})")
+    return True
+
+
 async def acquire_slot(priority: int = 1, prefix_key: str = "", req_id: int = 0, est_tokens: int = 0) -> Tuple[bool, str]:
     """
     Acquire an execution slot with Tiered Dynamic Queue Management, Priority Scheduling, Anti-Herd Extension,
@@ -836,9 +862,12 @@
                     )
                     return True, "direct"
 
-            # 2. Check if queue is already full -> immediate fast-fail
+            # 2. Queue full: a P0 takes the spot of the newest lower-priority waiter (that waiter gets an
+            #    immediate 429 "preempted_by_p0", the same answer it would have got arriving one moment later).
+            #    Everyone else, or a P0 facing a queue of only P0s, fast-fails as before.
             if len(waiting_queue) >= queue_max:
-                return False, "queue_full"
+                if not (P0_PREEMPT_ENABLED and priority == 0 and _preempt_for_p0_locked()):
+                    return False, "queue_full"
 
             # 3. Enter tiered queue with priority
             pos = len(waiting_queue)
@@ -865,6 +894,8 @@
                         if waiter.promoted:
                             slot_acquired = True
                             return True, "promoted"
+                        if waiter.preempted:
+                            return False, "preempted_by_p0"
 
                         # Anti-Herd Extension Check (restored to 5.0s P11 baseline)
                         can_extend = False
@@ -913,6 +944,10 @@
                     )
                     return True, "promoted"
 
+                if waiter.preempted:
+                    logger.warning(f"Queue spot taken by an arriving P0 (prio={priority}, pos {cur_pos+1}) -> fast-fail 429")
+                    return False, "preempted_by_p0"
+
                 # Position advanced! Reset event, clear extension flag for new tier, and loop
                 waiter.event.clear()
                 waiter.extended = False
```

## 3. Candidate scheduling code in full (Waiter, get_timeout, _can_run_priority_locked, _compute_waiter_score, _wake_next_locked, _preempt_for_p0_locked, acquire_slot, release_slot)
```python
class Waiter:
    def __init__(self, pos: int, priority: int = 1, prefix_key: str = "", est_tokens: int = 0):
        self.pos = pos
        self.priority = priority  # 0: interactive/foreground, 1: normal, 2: background/batch
        self.prefix_key = prefix_key
        self.est_tokens = est_tokens
        self.promoted = False
        self.preempted = False  # set when a P0 arriving at a full queue takes this waiter's spot
        self.extended = False
        self.deadline = 0.0
        self.enqueued_at = time.monotonic()
        self.event = asyncio.Event()


class SingleFlightEntry:
def get_timeout(pos: int, priority: int = 1) -> float:
    timeouts = state.get("tiered_timeouts", [25.0, 22.0, 19.0, 16.0, 13.0, 10.0, 7.0, 4.0])
    base_t = timeouts[pos] if pos < len(timeouts) else (timeouts[-1] if timeouts else 5.0)
    if priority == 0:
        # Adaptive P0 timeout (Astra & Opus 5.5 recommendation):
        # Allow up to 16.0s at queue head (never clamped below 14.0s) so interactive/Turn 2 requests
        # can cross the 12-15s GPU batch cycle without premature decapitation!
        return max(14.0, min(base_t, 16.0))
    # Background tasks get the full tiered timeout matrix (matching P11 baseline, up to 25.0s)
    return base_t


def resolve_limit(model_ids: list[str]) -> tuple[str, int]:
def _can_run_priority_locked(priority: int, est_tokens: int = 0) -> bool:
    """
    Checks whether a request with `priority` is eligible to take an active GPU slot.
    Enforces total concurrency limit (8 slots).
    Optimal Erlang-Pooling Safe Work Stealing (Opus 5.5 + Astra consensus):
      - Slots 1~6: Standard pool for all priorities (P0, P1, P2).
      - Slot 7: Borrowable by P2 if no RUNNABLE urgent waiter is in queue (prevents prefill deadlock).
      - Slot 8: Absolute Sacred Reservation for P0/P1. P2 NEVER allowed into Slot 8.
    Dynamic Prefill Admission Barrier (aligned with 3.05 GiB steady-state watermark):
      - Memory ladder: >= 3.05 GiB -> allow 3 large prefills; >= 2.65 GiB -> allow 2; < 2.65 GiB -> allow 1.
      - P0 is exempt from prefill barrier if free RAM >= 2.65 GiB to protect interactive SLA.
    """
    limit = state["current_limit"]
    active = state["active_running"]
    bg_active = state["bg_running"]

    if active >= limit:
        return False

    if priority >= 2:
        # Total cluster limit is 8. Slot 8 is sacred for P0/P1.
        # P2 is allowed up to 7 slots total (Slots 1-6 standard, Slot 7 borrowable).
        if active >= 7:
            return False

        # Safe Work Stealing on Slot 7 (active == 6):
        # P2 can borrow Slot 7 if and only if NO runnable urgent waiter (P0/P1) is waiting in queue.
        if active == 6:
            has_runnable_urgent = any(
                w.priority < 2 and _can_run_priority_locked(w.priority, w.est_tokens)
                for w in waiting_queue
            )
            if has_runnable_urgent:
                return False

        # Enforce ceiling on total background concurrency (up to 7)
        bg_max = state.get("background_max_slots", 7)
        if bg_active >= bg_max:
            return False

    # Dynamic Prefill Admission Barrier (aligned with 3.05 GiB steady-state watermark)
    # Threshold at 20,000 tokens prevents 12K code prompts from being blocked
    if est_tokens > LARGE_PREFILL_TOKEN_THRESHOLD:
        free_ram = get_host_free_memory_gib()
        # Memory ladder: >= 3.05 GiB permits 3 large prefills; >= 2.65 GiB permits 2; < 2.65 GiB permits 1
        max_large = 3 if free_ram >= 3.05 else (2 if free_ram >= 2.65 else 1)
        if priority > 0:
            if free_ram < 2.65 or state.get("active_large_prefills", 0) >= max_large:
                return False
        else:
            if free_ram < 2.65:
                return False

    return True


def _compute_waiter_score(priority: int, prefix_key: str, enqueued_at: float, now_mono: float) -> Tuple[int, int, float]:
    """
    Unified scheduling score used by both Direct Path and `_wake_next_locked`:
      1. Hard Anti-Starvation Ceiling: Any request waiting >= 15s gets elevated to top priority 0
         and `is_cold = 0` to prevent Head-of-Line inversion from newer short tasks.
      2. Cache-Aware Priority Elevation (Astra recommendation):
         Requests matching a warm committed prefix in engine RAM get a 1-tier priority bonus
         to ensure they are dispatched before the LRU cache window expires.
      3. Effective priority: P2 ages to priority 1 after 8s (P0=0 always stays strictly highest).
      4. Monotonic enqueue timestamp (FIFO).
    """
    wait_s = max(0.0, now_mono - enqueued_at)
    if wait_s >= 15.0:
        # Anti-Starvation Ceiling reached: elevate to highest rank
        return (0, 0, enqueued_at)

    is_warm = 0 if (prefix_key and prefix_committed.get(prefix_key, 0.0) > now_mono) else 1
    eff_prio = priority
    # Warm cache promotion: promote by one priority tier to service within LRU cache lifetime
    if is_warm == 0 and eff_prio > 0:
        eff_prio -= 1

    eff_prio = max(1, eff_prio - int(wait_s // 8.0)) if eff_prio >= 2 else eff_prio
    return (eff_prio, is_warm, enqueued_at)


def _wake_next_locked():
    """
    Promote eligible waiting requests using unified `_compute_waiter_score`.
    """
    limit = state["current_limit"]
    promoted_any = False
    now_mono = time.monotonic()
    while state["active_running"] < limit and len(waiting_queue) > 0:
        best_idx = -1
        best_score = (999, 999, float("inf"))
        for i, w in enumerate(waiting_queue):
            if not _can_run_priority_locked(w.priority, w.est_tokens):
                continue
            score = _compute_waiter_score(w.priority, w.prefix_key, w.enqueued_at, now_mono)
            if score < best_score:
                best_score = score
                best_idx = i

        if best_idx < 0:
            break

        promoted_waiter = waiting_queue[best_idx]
        del waiting_queue[best_idx]

        promoted_waiter.promoted = True
        state["active_running"] += 1
        if promoted_waiter.priority >= 2:
            state["bg_running"] += 1
        if promoted_waiter.est_tokens > LARGE_PREFILL_TOKEN_THRESHOLD:
            state["active_large_prefills"] = state.get("active_large_prefills", 0) + 1
        promoted_waiter.event.set()
        promoted_any = True

    if promoted_any:
        for i, w in enumerate(waiting_queue):
            if w.pos != i:
                w.pos = i
                w.extended = False  # fresh tier gets fresh extension rights
                w.event.set()
    state["waiting_in_queue"] = len(waiting_queue)
    _sync_cluster_shm()


async def monitor_upstream_model():
def _preempt_for_p0_locked() -> bool:
    """Free one queue spot for an arriving P0 when the queue is full.
    Victim: the waiter with the highest (least urgent) raw priority, newest first, so the request that has
    waited least loses its spot. P0 waiters are never taken. Queue size comes from config (scale-free)."""
    cands = [w for w in waiting_queue if w.priority > 0 and not w.promoted]
    if not cands:
        return False
    victim = max(cands, key=lambda w: (w.priority, w.enqueued_at))
    idx = waiting_queue.index(victim)
    del waiting_queue[idx]
    victim.preempted = True
    victim.event.set()
    for i in range(idx, len(waiting_queue)):
        w = waiting_queue[i]
        if w.pos != i:
            w.pos = i
            w.extended = False
            w.event.set()
    state["waiting_in_queue"] = len(waiting_queue)
    state["p0_preemptions"] = state.get("p0_preemptions", 0) + 1
    logger.info(f"P0 preemption: took queue spot of prio={victim.priority} waiter (was pos {idx+1})")
    return True


async def acquire_slot(priority: int = 1, prefix_key: str = "", req_id: int = 0, est_tokens: int = 0) -> Tuple[bool, str]:
    """
    Acquire an execution slot with Tiered Dynamic Queue Management, Priority Scheduling, Anti-Herd Extension,
    and Leak-Free Strata Single-Flight Prefix Coordination.
    priority: 0 = high/foreground, 1 = normal, 2 = background/batch.
    """
    leader_entry: Optional[SingleFlightEntry] = None
    registered_as_leader = False

    if prefix_key:
        now_mono = time.monotonic()
        async with prefix_lock:
            # Prune expired committed prefixes and stale inflight entries
            expired_c = [k for k, exp in prefix_committed.items() if exp <= now_mono]
            for k in expired_c:
                del prefix_committed[k]
            stale_if = [k for k, ent in prefix_inflight.items() if (now_mono - ent.created_at) > 45.0]
            for k in stale_if:
                ent = prefix_inflight.pop(k)
                ent.status = "FAILED"
                ent.event.set()

            if prefix_key in prefix_committed:
                # Prefix is already warm in engine RAM cache! Skip Single-Flight serialization.
                pass
            elif prefix_key in prefix_inflight:
                ent = prefix_inflight[prefix_key]
                if ent.waiters < MAX_SINGLEFLIGHT_WAITERS:
                    ent.waiters += 1
                    leader_entry = ent
            else:
                prefix_inflight[prefix_key] = SingleFlightEntry(owner_id=req_id)
                registered_as_leader = True

    if leader_entry is not None:
        logger.info(f"Single-Flight Delay-Hit Mitigation: Waiting for leader prefill [prefix: {prefix_key}]...")
        # For Priority 0 interactive requests, wait at most 3.0s on leader
        sf_timeout = min(SINGLEFLIGHT_WAIT_TIMEOUT, 3.0 if priority == 0 else 8.0)
        try:
            await asyncio.wait_for(leader_entry.event.wait(), timeout=sf_timeout)
            logger.info(
                f"Single-Flight Leader finished (status={leader_entry.status}): "
                f"Follower proceeding [prefix: {prefix_key}]"
            )
        except asyncio.TimeoutError:
            logger.warning(f"Single-Flight Leader wait timed out for prefix {prefix_key}, falling back to normal acquire.")
        finally:
            async with prefix_lock:
                leader_entry.waiters = max(0, leader_entry.waiters - 1)

    slot_acquired = False
    try:
        async with queue_lock:
            limit = state["current_limit"]
            queue_max = state["queue_buffer"]
            bg_max = state.get("background_max_slots", 5)

            # Background queue buffer partition:
            # Low-priority background tasks (prio >= 2) cannot consume more than queue_max - 2 spots,
            # so at least 2 queue spots stay free for interactive P0 / normal P1. With 1 spot (the old rule) a P2
            # burst that filled 7/8 left room for one queued P0, and the next P0 got queue_full (OmniScenario-1h
            # 2026-11-15 burst1: 16 P2 + 2 P0 -> 1 P0 rejected).
            if priority >= 2 and len(waiting_queue) >= max(1, queue_max - 2):
                return False, "bg_queue_capacity_reached"

            # 1. Direct GPU execution if eligible and nobody waiting ahead with better unified score
            if _can_run_priority_locked(priority, est_tokens):
                now_m = time.monotonic()
                incoming_score = _compute_waiter_score(priority, prefix_key, now_m, now_m)
                has_better_waiting = any(
                    _can_run_priority_locked(w.priority, w.est_tokens)
                    and _compute_waiter_score(w.priority, w.prefix_key, w.enqueued_at, now_m) <= incoming_score
                    for w in waiting_queue
                )
                if not has_better_waiting:
                    state["active_running"] += 1
                    if priority >= 2:
                        state["bg_running"] += 1
                    if est_tokens > LARGE_PREFILL_TOKEN_THRESHOLD:
                        state["active_large_prefills"] = state.get("active_large_prefills", 0) + 1
                    slot_acquired = True
                    _sync_cluster_shm()
                    logger.info(
                        f"Direct GPU execution [running: {state['active_running']}/{limit}, bg: {state['bg_running']}/{bg_max}, prio: {priority}, est_tok: {est_tokens}] "
                        f"(model: {state['current_model']})"
                    )
                    return True, "direct"

            # 2. Queue full: a P0 takes the spot of the newest lower-priority waiter (that waiter gets an
            #    immediate 429 "preempted_by_p0", the same answer it would have got arriving one moment later).
            #    Everyone else, or a P0 facing a queue of only P0s, fast-fails as before.
            if len(waiting_queue) >= queue_max:
                if not (P0_PREEMPT_ENABLED and priority == 0 and _preempt_for_p0_locked()):
                    return False, "queue_full"

            # 3. Enter tiered queue with priority
            pos = len(waiting_queue)
            waiter = Waiter(pos, priority=priority, prefix_key=prefix_key, est_tokens=est_tokens)
            waiting_queue.append(waiter)
            state["waiting_in_queue"] = len(waiting_queue)
            _sync_cluster_shm()
            initial_timeout = get_timeout(pos, priority)
            waiter.deadline = asyncio.get_event_loop().time() + initial_timeout
            logger.info(
                f"Entered standby queue at position {pos+1}/{queue_max} (prio={priority}, initial timeout={initial_timeout:.1f}s)"
            )

        # Wait outside lock
        try:
            cur_timeout = initial_timeout
            while True:
                cur_pos = waiter.pos
                waiter.deadline = asyncio.get_event_loop().time() + cur_timeout
                try:
                    await asyncio.wait_for(waiter.event.wait(), timeout=cur_timeout)
                except asyncio.TimeoutError:
                    async with queue_lock:
                        if waiter.promoted:
                            slot_acquired = True
                            return True, "promoted"
                        if waiter.preempted:
                            return False, "preempted_by_p0"

                        # Anti-Herd Extension Check (restored to 5.0s P11 baseline)
                        can_extend = False
                        if not waiter.extended:
                            now = asyncio.get_event_loop().time()
                            ext_threshold = state.get("extension_seconds", 5.0)
                            for w in waiting_queue:
                                if w.pos < waiter.pos:
                                    rem = w.deadline - now
                                    if rem <= ext_threshold:
                                        can_extend = True
                                        break

                        if can_extend:
                            waiter.extended = True
                            # Grant extra breathing room (+8.0s) for heavy root prompts (>12K) to prevent decapitation
                            cur_timeout = 8.0 if (waiter.est_tokens > 12000 and waiter.pos <= 2) else state.get("extension_seconds", 5.0)
                            waiter.deadline = asyncio.get_event_loop().time() + cur_timeout
                            logger.info(
                                f"Anti-herd extension: Waiter at pos {waiter.pos+1} (prio={priority}, est={waiter.est_tokens}) EXTENDED by {cur_timeout:.1f}s "
                                "(waiter ahead is about to exit/promote)"
                            )
                            continue

                        # Cannot extend or already extended once -> Dropout to 429
                        if waiter in waiting_queue:
                            idx = waiting_queue.index(waiter)
                            del waiting_queue[idx]
                            for i in range(idx, len(waiting_queue)):
                                w = waiting_queue[i]
                                if w.pos != i:
                                    w.pos = i
                                    w.extended = False
                                    w.event.set()
                            state["waiting_in_queue"] = len(waiting_queue)
                    logger.warning(
                        f"Tiered queue timeout at position {cur_pos+1} (extended={waiter.extended}) -> fast-fail 429"
                    )
                    return False, f"tiered_timeout_pos_{cur_pos+1}"

                # Waiter was signaled
                if waiter.promoted:
                    slot_acquired = True
                    logger.info(
                        f"Promoted to GPU execution [running: {state['active_running']}/{state['current_limit']}, bg: {state['bg_running']}/{state['background_max_slots']}]"
                    )
                    return True, "promoted"

                if waiter.preempted:
                    logger.warning(f"Queue spot taken by an arriving P0 (prio={priority}, pos {cur_pos+1}) -> fast-fail 429")
                    return False, "preempted_by_p0"

                # Position advanced! Reset event, clear extension flag for new tier, and loop
                waiter.event.clear()
                waiter.extended = False
                cur_timeout = get_timeout(waiter.pos, waiter.priority)
                logger.info(
                    f"Queue position advanced to {waiter.pos+1}/{state['queue_buffer']}! Timeout reset to {cur_timeout}s"
                )

        except asyncio.CancelledError:
            async with queue_lock:
                if waiter.promoted:
                    state["active_running"] = max(0, state["active_running"] - 1)
                    if priority >= 2:
                        state["bg_running"] = max(0, state["bg_running"] - 1)
                    _wake_next_locked()
                elif waiter in waiting_queue:
                    idx = waiting_queue.index(waiter)
                    del waiting_queue[idx]
                    for i in range(idx, len(waiting_queue)):
                        w = waiting_queue[i]
                        if w.pos != i:
                            w.pos = i
                            w.extended = False
                            w.event.set()
                    state["waiting_in_queue"] = len(waiting_queue)
            raise
    finally:
        # CRITICAL FIX (P0-1): If Leader failed to acquire a slot (429 or CancelledError),
        # immediately release `prefix_inflight` so followers never hang for 30s on a dead leader!
        if registered_as_leader and not slot_acquired:
            await _release_prefix(prefix_key, req_id, committed=False)


async def release_slot(priority: int = 1, est_tokens: int = 0):
    async with queue_lock:
        state["active_running"] = max(0, state["active_running"] - 1)
        if priority >= 2:
            state["bg_running"] = max(0, state["bg_running"] - 1)
        if est_tokens > LARGE_PREFILL_TOKEN_THRESHOLD:
            state["active_large_prefills"] = max(0, state.get("active_large_prefills", 1) - 1)
        _wake_next_locked()


@asynccontextmanager
```

## 4. Live config.json
```json
{
  "upstream_url": "http://127.0.0.1:8888",
  "listen_host": "0.0.0.0",
  "listen_port": 8889,
  "model_limits": {
    "dsv41": 2,
    "DeepSeek-V4.1-Flash-EXL3": 2,
    "DeepSeek-V4.1-Flash-1214-TF": 8,
    "DeepSeek-V4.1-Flash-TF": 8,
    "DeepSeek-V4.1-Flash-1017-TF": 8,
    "GLM-5.3-Flash": 4,
    "GLM-5.3-Flash-EXL3": 4
  },
  "default_limit": 8,
  "queue_buffer": 8,
  "background_max_slots": 7,
  "tiered_timeouts": [
    25.0,
    22.0,
    19.0,
    16.0,
    13.0,
    10.0,
    7.0,
    4.0
  ],
  "extension_seconds": 5.0,
  "poll_interval_seconds": 3
}
```

## 5. Offline mock replay (benchmarks/run_p0_preempt_mock.py, 30 trials per arm)
```python
#!/usr/bin/env python3
"""Offline burst2 replay: a copy of a proxy.py (old = served 6003532d, new = P0 queue preemption candidate) on a scratch
port in front of a mock engine. Nothing touches :8888/:8889, /dev/shm/dgx_cluster_state, the audit log or cold-KV.

Each trial rebuilds the OmniScenario burst2 state seen in production:
  8/8 slots held (7 P2 + 1 P1 "HOLD" requests the mock keeps open), 1 main-load P2 already queued,
  then an open-loop burst of 6 P0 + 6 P1 + 6 P2 short requests in a seeded random order within ~50 ms,
  then the holders are released and everything drains.
Per trial it records status by priority and reject reasons. Extra fixed cases:
  - p0_only_queue: queue full of P0 -> the next P0 still gets queue_full (no P0 ever evicts a P0)
  - no_p0_burst: 6 P1 + 6 P2 burst, no P0 -> both arms must give identical per-priority results
ORDER: "shuffle" = seeded random arrival order, 50 ms spread; "prod" = OmniScenario order (6 P0, 6 P1, 6 P2 handed to a
18-thread pool at once, so arrival order is only thread jitter), the shape of the production burst2 failures.
usage: run_p0_preempt_mock.py OUT_DIR ARM_DIR MOCK_PORT PROXY_PORT TRIALS SEED ORDER
"""
import http.server, json, os, random, shutil, socketserver, subprocess, sys, threading, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor

OUT, ARM, MOCK_PORT, PROXY_PORT, TRIALS, SEED, ORDER = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6]), sys.argv[7]
OUT = os.path.abspath(OUT); os.makedirs(OUT, exist_ok=True)
VENV = "/home/joseyarashio/spark-fastfail-proxy/.venv/bin"
MODEL = "DeepSeek-V4.1-Flash-1214-TF"
release = threading.Event()


class Mock(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def _send(self, obj):
        b = json.dumps(obj).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        self._send({"object": "list", "data": [{"id": MODEL, "object": "model"}]})

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n) or b"{}")
        text = json.dumps(body.get("messages"))
        if "HOLD" in text:
            release.wait(60)
        else:
            time.sleep(0.05)
        self._send({"id": "mock", "object": "chat.completion", "model": MODEL,
                    "choices": [{"index": 0, "message": {"role": "assistant", "content": "OK"}, "finish_reason": "stop"}],
                    "usage": {"prompt_tokens": 5, "completion_tokens": 1, "total_tokens": 6}})


class TServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def prepare():
    work = os.path.join(OUT, "proxy_copy")
    shutil.rmtree(work, ignore_errors=True); os.makedirs(work)
    src = open(os.path.join(ARM, "proxy.py")).read()
    assert "/dev/shm/dgx_cluster_state" in src
    src = src.replace("/dev/shm/dgx_cluster_state", os.path.join(work, "cluster_state"))
    open(os.path.join(work, "proxy.py"), "w").write(src)
    ck = open(os.path.join(ARM, "cold_kv.py")).read()
    a = 'Path("/home/joseyarashio/.cache/dgx_cold_kv")'
    assert a in ck
    open(os.path.join(work, "cold_kv.py"), "w").write(ck.replace(a, f'Path("{os.path.join(work, "cold_kv")}")'))
    cfg = json.load(open(os.path.join(ARM, "config.json")))
    cfg.update(upstream_url=f"http://127.0.0.1:{MOCK_PORT}", listen_port=PROXY_PORT)
    json.dump(cfg, open(os.path.join(work, "config.json"), "w"))
    return work


def call(prio, text, timeout=90):
    body = {"model": MODEL, "messages": [{"role": "user", "content": text}], "max_tokens": 16, "reasoning_effort": "none"}
    req = urllib.request.Request(f"http://127.0.0.1:{PROXY_PORT}/v1/chat/completions", json.dumps(body).encode(),
                                 {"Content-Type": "application/json", "X-Priority": str(prio)})
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            r.read(); return {"prio": prio, "status": r.status, "reason": None, "wall": round(time.time() - t, 3)}
    except urllib.error.HTTPError as e:
        msg = e.read().decode(errors="ignore")
        reason = msg.split("reason: ")[1].split(",")[0] if "reason: " in msg else None
        return {"prio": prio, "status": e.code, "reason": reason, "wall": round(time.time() - t, 3)}


def status():
    return json.loads(urllib.request.urlopen(f"http://127.0.0.1:{PROXY_PORT}/proxy/status", timeout=3).read())


def wait_state(running, waiting, t=10):
    end = time.time() + t
    while time.time() < end:
        s = status()
        if s["active_running"] == running and s["waiting_in_queue"] == waiting:
            return True
        time.sleep(0.02)
    return False


def trial(ex, burst, tag):
    release.clear()
    holders = [ex.submit(call, 2, f"HOLD {tag} {i} {time.time_ns()}") for i in range(7)]
    assert wait_state(7, 0), status()
    holders.append(ex.submit(call, 1, f"HOLD {tag} p1 {time.time_ns()}"))
    assert wait_state(8, 0), status()
    main_q = ex.submit(call, 2, f"HOLD {tag} mainq {time.time_ns()}")
    assert wait_state(8, 1), status()
    futs = []
    if ORDER == "prod":
        bex = ThreadPoolExecutor(len(burst))
        futs = [bex.submit(call, p, f"[{time.time_ns()}] {tag} burst {i} Reply with the word OK.") for i, p in enumerate(burst)]
    else:
        for i, p in enumerate(burst):
            futs.append(ex.submit(call, p, f"[{time.time_ns()}] {tag} burst {i} Reply with the word OK."))
            time.sleep(0.05 / len(burst))
    time.sleep(0.6)  # all burst requests have been admitted or rejected (rejects return in ms)
    release.set()
    rows = [f.result() for f in futs]
    for f in holders + [main_q]:
        f.result()
    assert wait_state(0, 0, 30), status()
    sc = {}
    for r in rows:
        k = f"p{r['prio']}:{r['status']}" + (f":{r['reason']}" if r["reason"] else "")
        sc[k] = sc.get(k, 0) + 1
    return {"tag": tag, "order": "".join(map(str, burst)), "by": sc,
            "p0_rejected": sum(1 for r in rows if r["prio"] == 0 and r["status"] == 429),
            "main_q_status": main_q.result()["status"], "rows": rows}


def p0_only_queue(ex):
    release.clear()
    holders = [ex.submit(call, 1, f"HOLD p0q {i} {time.time_ns()}") for i in range(8)]
    assert wait_state(8, 0), status()
    qs = [ex.submit(call, 0, f"HOLD p0q q{i} {time.time_ns()}") for i in range(8)]
    assert wait_state(8, 8), status()
    extra = call(0, f"[{time.time_ns()}] p0q extra")
    release.set()
    for f in holders + qs:
        f.result()
    assert wait_state(0, 0, 30), status()
    return {"case": "p0_only_queue", "extra_p0": extra, "pass": extra["status"] == 429 and extra["reason"] == "queue_full"}


def main():
    work = prepare()
    mock = TServer(("127.0.0.1", MOCK_PORT), Mock)
    threading.Thread(target=mock.serve_forever, daemon=True).start()
    env = dict(os.environ, SPARK_PROXY_AUDIT_LOG=os.path.join(OUT, "audit.jsonl"))
    proc = subprocess.Popen([f"{VENV}/uvicorn", "proxy:app", "--host", "127.0.0.1", "--port", str(PROXY_PORT)], cwd=work, env=env,
                            stdout=open(os.path.join(OUT, "proxy.log"), "w"), stderr=subprocess.STDOUT)
    try:
        for _ in range(60):
            try:
                status(); break
            except Exception:
                time.sleep(0.5)
        for _ in range(40):
            if status()["concurrency_limit"] == 8:
                break
            time.sleep(0.5)
        assert status()["concurrency_limit"] == 8 and status()["queue_buffer"] == 8, status()
        rnd = random.Random(SEED)
        out = open(os.path.join(OUT, "trials.jsonl"), "w")
        with ThreadPoolExecutor(64) as ex:
            fixed = [p0_only_queue(ex)]
            nb = trial(ex, [1] * 6 + [2] * 6, "no_p0_burst"); nb["case"] = "no_p0_burst"; fixed.append(nb)
            for t in range(TRIALS):
                b = [0] * 6 + [1] * 6 + [2] * 6
                if ORDER == "shuffle":
                    rnd.shuffle(b)
                r = trial(ex, b, f"t{t}")
                out.write(json.dumps(r) + "\n"); out.flush()
        json.dump(fixed, open(os.path.join(OUT, "fixed.json"), "w"), indent=1)
        print("done", TRIALS)
    finally:
        release.set()
        proc.terminate(); proc.wait(timeout=10)
        mock.shutdown()


if __name__ == "__main__":
    main()
```

### Mock results (aggregated over 30 trials; keys are prio:status[:reason])
- order=prod arm=old: trials with P0 rejected = 4/30; P0-rejected distribution {0: 26, 1: 4}; queued main-load P2 status {200: 30}; totals {'p0:200': 176, 'p0:429:queue_full': 4, 'p1:200': 34, 'p1:429:queue_full': 146, 'p2:429:bg_queue_capacity_reached': 180}; p0_only_queue pass=True; no_p0_burst {'p1:200': 6, 'p2:429:bg_queue_capacity_reached': 6}
- order=prod arm=new: trials with P0 rejected = 0/30; P0-rejected distribution {0: 30}; queued main-load P2 status {200: 20, 429: 10}; totals {'p0:200': 180, 'p1:200': 40, 'p1:429:queue_full': 140, 'p2:429:bg_queue_capacity_reached': 180}; p0_only_queue pass=True; no_p0_burst {'p1:200': 6, 'p2:429:bg_queue_capacity_reached': 6}
- order=shuffle arm=old: trials with P0 rejected = 30/30; P0-rejected distribution {3: 12, 4: 13, 1: 1, 2: 2, 5: 1, 6: 1}; queued main-load P2 status {200: 30}; totals {'p0:200': 76, 'p0:429:queue_full': 104, 'p1:200': 84, 'p1:429:queue_full': 96, 'p2:200': 50, 'p2:429:bg_queue_capacity_reached': 130}; p0_only_queue pass=True; no_p0_burst {'p1:200': 6, 'p2:429:bg_queue_capacity_reached': 6}
- order=shuffle arm=new: trials with P0 rejected = 0/30; P0-rejected distribution {0: 30}; queued main-load P2 status {429: 26, 200: 4}; totals {'p0:200': 180, 'p1:200': 56, 'p1:429:preempted_by_p0': 28, 'p1:429:queue_full': 96, 'p2:429:bg_queue_capacity_reached': 130, 'p2:429:preempted_by_p0': 50}; p0_only_queue pass=True; no_p0_burst {'p1:200': 6, 'p2:429:bg_queue_capacity_reached': 6}

## 6. Production evidence
- burst2 P0 rejected with the served proxy 6003532d: 7 of 51 earlier scenario runs (events.jsonl scan); every case shows
  status p0:200=5, p0:429=1. k1028 full regression proxy journal 13:05:41: queue = 1 main-load P2 + 5 burst P0 + 2 burst P1
  -> 8/8, the 6th P0 got queue_full. burst1 (16 P2 + 2 P0): 1 P0 reject in 62 runs, only on an older proxy (820be1d6, K=1).
- k1028 burst2 retest (3 reps, served proxy): 0/3 P0 rejects; P0 arrived first in the queue in r1.
- Audit log ~/.cache/spark-proxy-audit/completions.jsonl, 91,295 rows (2026-11-14 .. 2026-12-29): external clients
  (non-127.0.0.1) sent P0 3,378 / P1 4,187 / P2 29,487 requests; external 429s = P1 tiered_timeout_pos_1 104 (all 2026-12-16,
  wall 25.0 s) + P2 tiered_timeout_pos_1 6; external P0 rejects = 0. All 18 P0 rejects (queue_full 10, tiered_timeout_pos_1 8)
  came from local harnesses.
- Burst requests are 'Reply with the word OK.' (max_tokens 64, effort none). Main load P2 requests can be long-prompt
  agent/code requests; a preempted P2 gets 429 with Retry-After: 1, and the harness client retries after 429 (backoff).


**Verdict: GO_WITH_CONDITIONS.** I found no state-corruption bug in the diff, but the stage as planned cannot show the fix works and under-prices its cost. C1–C5 must be in the gate file before the run; C6–C7 before the candidate is kept.

## Findings

**1. Wake paths and counters — Low (no defect introduced by the diff)**
- **Promoted vs preempted:** victims come only from `waiting_queue`, and promoted waiters are already removed, so a waiter can never be both. The `not w.promoted` filter is redundant.
- **Event wake and coincident timeout:** both paths check `promoted` then `preempted`. The timeout path does so under `queue_lock` and returns before the dropout code.
- **Lost wakeups:** none possible, since there is no `await` between the flag checks and `event.clear()`.
- **Counters:** a victim never incremented any counter, and `waiting_in_queue` is reset from `len()`.
- **Leader victim:** the return passes through `finally`, which calls `_release_prefix(committed=False)`.
- **Cancelled victim:** matches neither branch of the `CancelledError` handler and re-raises cleanly.
- **Side effect:** every waiter behind the victim gets a fresh tier timeout and extension right, as in existing renumber paths.
- **Pre-existing drift:** the `CancelledError` + promoted branch never decrements `active_large_prefills`, which would tighten the prefill barrier for P1/P2.
- **Action:** fix the `active_large_prefills` decrement separately and add the idle-counter gate (C4).

**2. P0 can still fail after evicting — Medium**
- An all-P0 queue still returns `queue_full`, by design.
- The preempting P0 enters at the last position with a 14 s timeout (`get_timeout` clamp). The audit already holds 8 local P0 `tiered_timeout_pos_1` rejects, so this path is real.
- A large-prefill P0 with free RAM below 2.65 GiB cannot run and will time out.
- The P0 client may disconnect after the eviction.
- In the last three cases a victim was killed for nothing.
- Whether G2 catches a timeout is unverified. Settle it with `grep -n p0_rejected` in the OmniScenario harness and summary source: does it count every non-200, including client-side timeouts?
- **Action:** redefine G2 as "every burst P0 returns 200; any 429 reason or client error fails".

**3. Victim policy contradicts operator points 3 and 4 — Medium**
- **Lost waiting time is not minimised.** Raw priority dominates enqueue time. In the documented production queue (1 main-load P2 + 5 P0 + 2 P1) the victim is the main-load P2: the oldest waiter, possibly a long-prompt agent request. Two milliseconds-old "Reply OK" P1s survive. The mock confirms it: main P2 got 429 in 10/30 prod-order trials.
- **"Same 429 as arriving a moment later" is false.** The victim may already have waited up to 25 s, or longer after position resets.
- **Preemption overrides the anti-starvation ceiling.** A P2 past 15 s scores (0,0,…) and is next to run, ahead of newer P0s, yet is still evictable. Aged (8 s) and warm-prefix waiters likewise.
- **Cost is not bounded cumulatively.** Sustained P0 arrivals turn the queue all-P0; P1 then gets `queue_full` indefinitely. A victim retrying after `Retry-After: 1` re-enters the same burst.
- **"About one P2 per burst" is optimistic.** The shuffle mock shows 78 victims in 30 bursts, 28 of them P1.
- **Priority may be self-declared.** The mock sets it with an `X-Priority` header and the proxy listens on 0.0.0.0. Whether production authenticates or limits it is unverified: `grep -n -i x-priority ~/spark-fastfail-proxy/proxy.py`.
- **Action:** C6.

**4. Scale-invariance — Low, untested**
- The new code uses only `len(waiting_queue)` and `queue_max`, with no literal 8.
- The mock asserts `concurrency_limit == 8 and queue_buffer == 8` and builds 7+1 holders, so the claim is verified at 8/8 only.
- Surrounding code is not scale-free (pre-existing): `active >= 7`, `active == 6`, `queue_max - 2`, an 8-entry `tiered_timeouts`. Config has models with limits 2 and 4.
- **Action:** C7.

**5. Mock fidelity — Medium**
- It is faithful for the admission race: old prod-order 4/30 (13%) against production 7/51 (13.7%), with the same queue shape.
- It cannot show any time-dependent behaviour, because holders release after 0.6 s and requests take 50 ms:
  - tiered timeouts and P0 enqueue-then-timeout;
  - 8 s aging, the 15 s ceiling and anti-herd extension;
  - warm prefixes and single-flight leader victims;
  - the large-prefill barrier, cancellation, streaming and client retries;
  - a victim whose timeout coincides with the eviction.
- `main_q` records status only, not reason, so the 10/30 are inferred to be preemptions.
- New-arm preemption fired in 10/30 trials against 4/30 old-arm rejections for nominally the same trigger. This is plausibly chance at n=30, but unexplained.
- **Action:** record the reason, and add the unit tests in C7.

**6. Gates and stage — High**
- **Miss chance.** At 13.7% the unchanged proxy passes G2 in 4 runs with probability 0.863⁴ ≈ 0.55 (0.52 at 15%). It already went 0/3 in the k1028 retest. A G2 pass is nearly uninformative.
- **Runs needed.** 95% confidence needs at least 21 clean burst2 runs; 90% needs 16.
- **G3 can pass vacuously.** With the same ≈55% probability, preemption never fires and the new code never executes live.
- **G3 exemption.** "External P0 caused it → reported, not failed" waives the only real-client harm case.
- **G3 false revert.** Local P0 probes hitting a full queue outside burst windows would trigger a revert despite correct behaviour.
- **Auto-restore.** It restarts the proxy mid-load with no quiet window. This drops in-flight streams and zeroes `active_running` while the engine may still be running orphaned requests, which would allow over-admission. Both effects are unverified: `systemctl cat spark-fastfail-proxy` for shutdown and worker settings, and the engine's disconnect handling.
- **Off switch.** `SPARK_PROXY_P0_PREEMPT` is read at import, so it also needs a restart.
- **Missing gates.** Nothing checks counter invariants or P0 timeouts.

**7. Honesty claim — supported, and it argues against urgency**
- 0 of 3,378 external P0 were rejected, a 95% upper bound of about 0.09%.
- No external `queue_full` or `bg_queue_capacity_reached` appears either, so external traffic has not met a full queue in six weeks.
- Real-client benefit and cost are therefore both about zero; this is a test-gate fix.
- Amending the gate to tolerate P0 rejects would weaken a defensible invariant, so I do not prefer it.
- New admission-path code justified only by gate stability must clear a stage that actually exercises it. Do not describe it as a client SLA improvement.

## Conditions

**Before the run (amend the gate file):**
- **C1 — Deterministic live probe.** In a quiet window, hold all slots with long generations, fill the queue with P1/P2, then send a P0. Repeat at least 5 times. Assert each time:
  - the P0 returns 200;
  - the victim gets 429 `preempted_by_p0` with `Retry-After`;
  - the victim's retry returns 200.
- **C2 — G2 redefined** as in finding 2. State in the file that 4 runs cannot confirm efficacy (55% false-pass). The efficacy decision rests on C1 plus at least 21 cumulative clean burst2 runs; the main-only run is the cheap one to repeat.
- **C3 — G3 tightened.**
  - At least one preemption row must be observed, otherwise the result is UNVERIFIED.
  - Each row logs victim priority, waited seconds and `est_tokens`.
  - An externally caused row blocks "keep" pending review.
  - Rows caused by local P0 probes are classified separately, not failed.
- **C4 — New G6.** After C1 and after each run, at idle, `/proxy/status` shows `active_running`, `waiting_in_queue`, `bg_running` and `active_large_prefills` all 0. Whether status exposes the last two is unverified; check the `/proxy/status` handler in `proxy.py`. Also require P0 `tiered_timeout` count = 0.
- **C5 — Safe restore.** Stop the load generator, wait for the quiet window and drain, then restart. Confirm the sha and that the engine has no in-flight requests.

**Before the candidate is kept:**
- **C6 — Victim guard.** Never evict a waiter past the 15 s ceiling, and preferably not one aged 8 s or more. Alternatively Johnny accepts the raw-priority policy in writing, with operator points 3 and 4 corrected.
- **C7 — Tests.**
  - Run the mock at limit and `queue_buffer` of 2 and 4.
  - Add asyncio unit tests for: victim-on-timeout, victim-as-leader, cancelled victim, ceiling-aged victim, and P0 timeout after eviction.
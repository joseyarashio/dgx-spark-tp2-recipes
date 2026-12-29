**VERDICT: GO_WITH_CONDITIONS — approve the mechanism for a controlled stage, but not the stage as presently gated.** The admission defect is credible, and the implementation is largely sound. The principal risks are fairness regression, insufficient verification of actual preemption, and an existing cancellation-accounting defect.

## Numbered findings

### 1. HIGH — Root cause established for the documented failure, not necessarily every historical failure

**Evidence:** The k1028 journal establishes a sufficient explanation: eight running requests, eight queued requests (1 P2 + 5 P0 + 2 P1), and the sixth P0 refused admission. The mock reproduces this without the real engine or driver.

The engine and driver can still influence queue occupancy through service time. They are unnecessary to reproduce the admission failure, not necessarily irrelevant to its frequency.

**Required action:** Describe the fix as eliminating a specific `queue_full` admission failure, not eliminating all P0 rejection mechanisms. The cause of all seven historical failures is **unverified**; inspect the corresponding proxy journals with `journalctl -u spark-fastfail-proxy --since ... --until ...` using each recorded burst2 timestamp.

### 2. LOW — Preemption and wake-up logic are sound under the shown locking model

**Evidence:**

| Interleaving | Assessment |
|---|---|
| Victim suspended in `wait_for` | `event.set()` wakes it; `preempted` returns the intended rejection. |
| Timeout concurrent with eviction | Timeout handler reacquires `queue_lock` and checks `preempted` before extension or removal. |
| Timeout removes waiter first | It is absent from the candidate list; no double removal. |
| Promotion wins first | Promotion removes the waiter under lock; it cannot subsequently be selected. |
| Eviction wins first | Removed waiter cannot subsequently be promoted. |
| Position advancement | Remaining waiters are renumbered, extension rights reset and events signaled, consistent with existing removal paths. |

There is no `await` between eviction and replacement under `queue_lock`. The helper correctly leaves active-slot counters unchanged.

A cancelled, already-evicted waiter is neither promoted nor present in the queue; cancellation cleanup therefore does not double-remove it. A failed single-flight leader reaches the existing `finally` cleanup.

**Required action:** Add deterministic timeout/eviction, cancellation/eviction and leader/follower tests. Actual prefix ownership checks and follower release are **unverified**: inspect `_release_prefix` in `results/p0_preempt_offline_20261229/new/proxy.py`.

### 3. HIGH — Existing promoted-cancellation path leaks large-prefill accounting

**Evidence:** `_wake_next_locked()` increments `active_large_prefills` when promoting a large request. If cancellation occurs before the promoted waiter completes acquisition, the `CancelledError` handler decrements `active_running` and potentially `bg_running`, but **not `active_large_prefills`**.

This can progressively restrict large-request admission. It predates the candidate; preemption itself does not introduce this leak. The shown eviction path maintains `waiting_in_queue` correctly.

**Required action:** Add a promoted-large-waiter cancellation test and verify all four counters after drain. Fix the missing decrement in a separately reviewed change, or explicitly document and isolate the pre-existing defect before attributing stage results to preemption.

### 4. HIGH — Admission protection is not completion protection

**Evidence:** An admitted P0 still faces a 14–16 s initial tier timeout, possible memory-barrier blocking, and single-flight delay. A large P0 blocked below 2.65 GiB can evict a runnable non-P0 and subsequently time out itself.

G2 should catch burst P0 timeout 429s if `p0_rejected` counts every such response, independent of reason. That implementation is **unverified**: inspect the scenario producer and gate parser using `grep -RIn 'p0_rejected' benchmarks/ run_p0preempt_stage.sh`.

**Required action:** Gate expected P0 request counts, successful completions, all rejection reasons and transport failures—not merely the absence of `queue_full`. Require both bursts to have fired.

### 5. HIGH — Raw-priority eviction overrides the advertised anti-starvation policy

**Evidence:** A 16-second-old P2 with effective score `(0, 0, ...)` loses to a newly queued P1 when selecting a victim. A warm P1 can likewise be evicted despite its dispatch promotion.

Newest-first minimizes lost waiting time **within the selected raw priority**, not globally. Repeated P0 arrivals can evict every successive P1 retry indefinitely. The 15 s ceiling protects dispatch ranking, not queue residency.

The victim's 429 is not equivalent to immediate refusal: it has already incurred waiting time, may have followers, and may generate retry traffic.

**Required action:** Explicitly approve strict admission priority over anti-starvation, or protect aged waiters and narrow the invariant. Record victim age, raw priority, effective score and retry outcomes. Require a sustained mixed-priority overload test before permanent adoption.

### 6. LOW — The new helper is scale-independent; the surrounding scheduler is not

**Evidence:** Preemption uses configured queue capacity and actual queue membership, with no hardcoded eight. However, existing background-slot restrictions hardcode six/seven, and `max(1, queue_max - 2)` cannot reserve two places in very small queues.

**Required action:** Test queue capacities 1, 2, 4 and 8 with multiple execution limits. Limit the scale-independence claim to the new eviction mechanism.

### 7. MEDIUM — Mock evidence is persuasive but has material coverage gaps

**Evidence:** The replay faithfully recreates saturation and arrival-order sensitivity. However:

- The summary reports shuffled old failures as 29/30; the supplied aggregate says **30/30**.
- Production-order trials are not paired by actual arrival order. Ten main-P2 rejections versus four old P0 failures cannot establish a one-for-one causal cost.
- Shuffled trials demonstrate P1 eviction too: 28 burst P1 preemptions.
- Holders release after 0.6 s, excluding realistic aging, timeout and prolonged overload behavior.
- The mock writes fixed-case pass results but does not assert them before successful exit.

**Required action:** Reconcile the aggregate discrepancy and make fixed-case failures fatal. Add a deterministic reproduction of the exact k1028 queue composition, asserting victim identity, P0 success, rejection reason and complete drain.

### 8. HIGH — G1–G5 are insufficient to demonstrate that the feature worked

**Evidence:** At the historical 7/51 failure rate, four independent control runs would all pass with probability

\[
(44/51)^4 \approx 55.4\%.
\]

Thus four clean runs are weak evidence of improvement. Approximately 21 independent runs would provide a 95% chance of observing at least one failure at that baseline rate.

G3 also permits zero preemptions and verifies temporal proximity rather than causality.

**Required action:** Require demonstrated preemption in a deterministic installed-candidate probe, verified feature enablement, and audit reconciliation between triggering P0 and victim. Four scenario runs are acceptable as regression smoke tests with that additional proof, not statistical validation.

Automatic restore is **unverified**: inspect `cat run_p0preempt_stage.sh` and `systemctl cat spark-fastfail-proxy`. Require verified control hash before replacement, failure/signal traps, rollback rehearsal, post-restore health/hash checks and exclusion of planned proxy restarts from crash accounting.

### 9. MEDIUM — Production benefit is unmeasured; a gate amendment is a legitimate alternative

**Evidence:** Zero external P0 rejections among 3,378 requests supports the operator's reported historical observation. It does not establish zero future cost or prove that no external P0 encountered a full queue and obtained direct execution.

**Required action:** If strict P0 admission is not a production requirement, prefer a deterministic admission-policy test and amend the stochastic scenario gate rather than changing production fairness solely to stabilize a benchmark.

## Conditions for GO

- [ ] Deterministic exact-state preemption probe, including off-switch control.
- [ ] Race, single-flight, cancellation and counter-drain tests.
- [ ] Fatal fixed-case assertions and complete P0 outcome accounting.
- [ ] Causal preemption audit, including victim waiting time.
- [ ] Reviewed and rehearsed automatic rollback.
- [ ] Explicit acceptance of the starvation trade-off before permanent deployment.

**Bottom line:** Stage the policy once these controls are in place. Do not equate four passing runs with evidence of production improvement, or benchmark stability with a client-facing justification for shipment.
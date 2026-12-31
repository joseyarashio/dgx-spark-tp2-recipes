ADOPT_WITH_CONDITIONS

**Approve a genuinely isolated observe-only shadow deployment. Do not enable `STALL_MODE=heal` yet.** V2 substantially improves the evidence and resolves the central question from v1: the detector can distinguish the measured legitimate workloads from a real, running-container follower freeze. However, the proposed promotion criterion—zero would-heal/anomaly lines—is insufficient, and the candidate as written is not an entirely passive shadow watchdog.

## Findings

1. **[blocker — shadow deployment] `STALL_MODE=observe` does not make the entire candidate observe-only.**

   The mode check exists only at the end of 2c. Paths 1, 2a and 2b still call `heal()`, which invokes the real starter unless `DRY_RUN=1`.

   Moreover, v2 changes restart detection and locking for **all existing recovery paths**. Replacing the production script with this candidate would therefore change production recovery behavior even in observe mode. Running it alongside the production watchdog without isolation could introduce a second active recovery controller.

   **Required:** retain the existing production watchdog unchanged. Run the shadow candidate with at least:

   ```bash
   STALL_MODE=observe
   DRY_RUN=1
   DEBUG=1
   ```

   Give it separate `LOG` and `STATE` files, and preferably a dedicated 2c-only entry point that skips the existing idle probe and recovery paths. Otherwise, the shadow's own 2b probes can generate additional traffic and interfere with observations.

   **Unverified:** exercise paths 1, 2a, 2b and 2c independently against the fake server with the proposed shadow service environment and a sentinel starter. Assert zero starter executions and no modification of the production state file.

2. **[blocker — heal promotion] The final 90-second probe creates a stale-verdict window.**

   V2 establishes 120 seconds of inactivity, sends the confirmation probe, waits up to 90 seconds, checks `/health`, and potentially restarts. It does **not** recheck the rails, engine fingerprint or running gauge after the probe fails.

   Consequently, a request can resume, complete or drain during the probe interval, yet the watchdog can still restart both ranks if that particular probe fails. The SIGSTOP drill demonstrates that a frozen engine can resume without restarting, making this a concrete recovery scenario worth protecting.

   The log also overstates the evidence: the reported 211 seconds of flatness includes approximately 90 seconds during which the candidate itself did not sample either signal. The independent sampler confirms flatness in this drill, but the production script cannot generally make that claim.

   **Required:** after an unsuccessful probe, reacquire valid metrics, verify running > 0, verify the same rail set and unchanged counters, and confirm that the engine fingerprint is unchanged before authorizing a restart. Any progress, drain or telemetry loss must cancel the verdict.

   **Unverified:** repeat S1 with `STALL_S=30 STALL_STEP=2 PROBE_S=15`, maintaining a hanging probe, and independently introduce at 35 seconds:

   - A rail increment.
   - An engine counter increment.
   - `requests_running=0`.
   - An unavailable metrics endpoint.
   - An unreadable rail counter.

   All five must produce no heal. The current code appears capable of healing in all five cases.

3. **[blocker — heal promotion] Manual restart exclusion remains incomplete.**  
   *V1 Fable #7; Astra #3 — partly resolved.*

   The watchdog-side `flock` is a genuine improvement. S13 and the initially failed S1 demonstrate that a held lock prevents starter execution. The successful S1 rerun establishes the positive path.

   Nevertheless, the manual starter does not acquire that lock. A manual restart can overlap a watchdog restart, and the residual race is not necessarily limited to the milliseconds before `heal()`: a manual invocation can also begin **after** the watchdog has acquired its lock and started recovery.

   `restart_running()` remains a heuristic. In particular, an editor invoked with `start-dsv41.sh` as its first argument satisfies the `argv[1]` comparison. S9b establishes only that the particular tested editor invocation was ignored.

   **Required:** implement shared restart serialization for every supported manual and automatic entry point, with one lock acquisition per restart. Preserve the process check as an optional early-exit optimization, not the safety boundary.

   **Unverified:** run these against an isolated fake starter using the production locking arrangement:

   - Hold a manual restart open, then trigger S1.
   - Start the manual restart while S1's final metrics response is blocked.
   - Start the manual restart after the watchdog has entered its starter.

   Assert that the maximum number of simultaneous starter executions is one. Also test a process executed as `vim /tmp/start-dsv41.sh` to verify the stated editor exclusion.

4. **[blocker — heal promotion] Telemetry validation is much stronger, but still accepts some malformed or incomplete inputs.**  
   *V1 Fable #6; Astra #1–2 — partly resolved.*

   The important v1 failures are addressed:

   - S6–S6d establish conservative handling of timeouts, HTTP 500 and missing progress metrics.
   - S7–S7e cover missing, malformed and empty counters, rail-set changes and DOWN-only discovery.
   - S2b proves that activity on the second rail independently vetoes recovery.

   Remaining issues:

   - `^[0-9.]+$` accepts invalid values such as `.` and `1.2.3`.
   - `curl -f` rejects HTTP errors but does not enforce the documented HTTP 2xx requirement. A redirect with an otherwise valid body is not explicitly rejected.
   - `active_rails()` silently omits a port whose state file cannot be read. If one relevant port is missing at baseline but another ACTIVE port remains, discovery succeeds with incomplete coverage.
   - Discovery establishes that some ACTIVE ports exist, not that every transport rail used by this deployment is represented.

   The last point matters because a legitimate 184-second prefill can have flat engine counters. Observing the wrong subset of rails can recreate the original false-heal condition.

   **Required:** validate numeric syntax, require an explicitly successful HTTP status, and establish expected transport coverage independently of whichever state files happen to be readable. Transport configuration or a verified rail inventory is appropriate; this does not require a hardcoded request-slot count.

   **Unverified:** repeat S1 with each of:

   - A progress value of `.` and then `1.2.3`.
   - HTTP 302 carrying an otherwise complete metrics body.
   - Rail A ACTIVE and flat, rail B carrying all legitimate traffic but with its state file absent before baseline acquisition.
   - An unreadable rail B state file at baseline while rail A remains discoverable.

   Expect degraded coverage and no heal in every case.

5. **[should] The real-wedge sensitivity blocker is resolved for the tested failure model.**  
   *V1 Fable #3; Astra #8 — resolved for SIGSTOP.*

   This is the strongest addition in v2.

   The approved production drill establishes all three previously unverified premises:

   - `/metrics` remained responsive.
   - `requests_running` remained positive.
   - ACTIVE-rail transmit counters remained flat for 213.8 seconds.

   Meanwhile, `/health` remained 200, rank1 remained running, and the unchanged production watchdog actually ran and took no action. The candidate emitted exactly the expected 2c would-heal decision with production defaults.

   Combined with S1's successful starter execution, this is persuasive evidence that the new branch performs its intended function.

   It does **not** establish sensitivity to every NCCL or GPU failure. A wedge that blocks `/metrics`, generates continuing transport traffic, or leaves other requests progressing can still escape detection. Those are limitations of the signal model, not reasons to reject this targeted detector.

6. **[should] The live prefill test now exercises the intended RoCE veto.**  
   *V1 Fable #1 — resolved.*

   V2 checks the rails before comparing the engine fingerprint and logs the cancellation reason. The prefill-only 400K workload lasted 185.9 seconds, longer than the configured stall window, with engine counters flat throughout.

   The supplied counts show:

   - Prefill-only: 33 rail-movement exits, one drained exit.
   - Mixed workload: 29 rail-movement exits, one drained exit.
   - Zero would-heal, anomaly or degraded-coverage lines.

   This resolves the ambiguity from v1. The detector is demonstrably using transport activity to protect an otherwise indistinguishable long prefill.

   **Nit:** correct the narrative claiming all 34 prefill-only runs exited on rail movement. The recorded distribution is 33 plus one drained.

7. **[should] Client-triggered false-heal risk is substantially reduced, but sustained backpressure remains unverified.**  
   *V1 Fable #2; Astra #4 — partly resolved.*

   The unread socket test now shows that the running gauge returned to zero at 35.5 seconds while the connection remained unread. The aborted stream returned to zero within four seconds. The candidate independently observed the drain.

   These results address the two specific gauge-leak concerns for the tested cases. Holding that same already-drained connection open for another 300 seconds would add comparatively little evidence.

   What has not been demonstrated is legitimate **sustained engine-side output backpressure** with running > 0 and both progress signals flat. A successful confirmation probe may protect against that state, but only if the probe can actually be served.

   **Unverified:** run sufficiently long non-reading streams to establish at least 180 seconds of actual server-side backpressure, including saturation of the configured serving capacity. Sample metrics and rail counters at 0.2 seconds and run the candidate with `DRY_RUN=1 STALL_MODE=observe DEBUG=1`. Expect no would-heal verdict during legitimate service.

8. **[should] The confirmation probe is a valuable improvement, but its failure semantics need verification.**  
   *V1 Fable #4 — implemented; partly verified.*

   S1p confirms that a successful probe converts inferred inactivity into an anomaly rather than a restart. The real drill confirms that a probe can time out during the target freeze.

   The dossier does not include the existing `probe()` implementation. It is therefore **unverified** whether authentication errors, admission rejection, malformed responses, local connection failures and actual generation timeouts are distinguished.

   Inspect it with:

   ```bash
   sed -n '/^probe()/,/^}/p' scripts/cluster_watchdog.candidate.sh
   ```

   Repeat S1 with the probe returning immediate HTTP 400, 401, 429 and 503 responses, then HTTP 200 with an invalid generation response. Record the decision in each case.

   A failed diagnostic caused by admission or configuration problems should not automatically be described as proof that the engine cannot make progress.

9. **[should] The 120-second threshold is well supported for measured workloads, not universally validated.**  
   *V1 Fable #8; Astra #4 — partly resolved.*

   The measured maximum legitimate gap of 2.22 seconds gives approximately **54× margin**. The full-size prefill and mixed workload provide meaningful evidence that 120 seconds is conservative on this deployment.

   The design is appropriately capacity-independent: it asks whether progress occurs, not whether throughput, occupancy or concurrency exceeds a fixed threshold. The owner’s objection to hardcoded slot counts is respected.

   However, capacity independence of the predicate does not establish that the maximum legitimate flat interval is invariant under every concurrency level or engine revision.

   **Unverified:** perform the outstanding full-concurrency capture with eight streams on the current configuration, including maximum-context and mixed prefill/decode workloads. Sample both signal families at 0.2 seconds and run the production-default observer throughout. Record the maximum legitimate busy-flat interval and resulting safety margin.

   Treat eight as the current test configuration, not a constant in the detector.

10. **[should] Engine progress vetoes and unrelated transport traffic can still mask wedges.**  
    *V1 Fable #5, #9–10; Astra #5 — partly resolved.*

    Removing `request_latency_seconds_count` resolves the specific risk that error completions or rejected requests could perpetually reset the stall window.

    The QP inventory strengthens the argument that the measured RoCE activity belongs to tensorfold. The timer evidence makes the idle blip explanation plausible, although it remains a correlation rather than a direct attribution.

    Residual blind spots:

    - A single stuck request while others progress.
    - A running=0, waiting>0 state.
    - Unrelated or background RDMA traffic.
    - A collective failure that continues transmitting.
    - A wedge that makes `/metrics` unavailable.

    **Unverified:** repeat S1 at `STALL_S=120`, independently injecting an unrelated rail increment and an engine-counter increment every 60 seconds. Expect no heal. Separately simulate `requests_running=0, requests_waiting=1` with the remaining watchdog inputs healthy and confirm the current coverage gap.

    Document these limitations explicitly for the owner. The detector identifies a **globally quiet, busy engine**, not arbitrary hung requests.

11. **[should] Shadow acceptance must measure coverage, not just absence of alarms.**  
    *V1 Fable #6; Astra #6 — partly resolved.*

    The new degraded-coverage logs are a substantial improvement. However, zero would-heal/anomaly lines can also result from an observer that never reaches 2c, consistently lacks valid telemetry, or repeatedly exits before establishing a busy baseline.

    Before promotion, require evidence of:

    - Successful scheduled observer executions.
    - Busy-window entries and reason-coded exits.
    - Real prefill, mixed decoding and representative concurrent traffic.
    - No unexplained would-heal or anomaly events.
    - No persistent degraded coverage or unexplained observer skips.
    - A functioning positive control, already substantially supplied by the SIGSTOP drill and S1.

    **Unverified:** run three consecutive observer invocations with `/health=200`, rank1 running and `/metrics` timing out. Confirm degraded-coverage visibility and an actionable persistent-degradation alert.

    Also verify actual shadow scheduling with:

    ```bash
    systemctl --user list-timers --all
    ```

    A quiet log alone is not an acceptance test.

12. **[should] Detection latency is improved, but the stated worst case is still not a strict bound.**  
    *V1 Fable #10–11; Astra #7 — partly resolved.*

    Wall-clock measurement addresses the accumulated-sleep problem. S10 demonstrates that slow successful metrics responses no longer simply add a full extra polling window.

    The nominal decision latency is now:

    - Timer delay: up to approximately 300 seconds.
    - Stall observation: 120 seconds.
    - Confirmation probe: up to 90 seconds.

    That is approximately **510 seconds (8 minutes 30 seconds)** before recovery begins, plus polling overshoot, baseline acquisition and other checks. Adding the stated recovery duration gives approximately **10 minutes 46 seconds to 14 minutes 30 seconds** from freeze to restored service under that nominal worst-timing scenario.

    This is not a guaranteed upper bound. The oneshot has an infinite start timeout, and `date +%s` is adjustable wall time rather than a monotonic clock.

    **Unverified:** repeat S10 with production defaults and 4.9-second successful metrics responses, measuring total elapsed time with `time`. Inspect timer semantics and service execution limits with:

    ```bash
    systemctl --user cat <watchdog>.timer <watchdog>.service
    systemctl --user list-timers --all
    ```

13. **[nit] Configuration and minor operational hardening.**  
    *V1 Fable #11; Astra #9 — mostly resolved.*

    S11–S11c demonstrate rejection of zero and noninteger timing configuration. S12 verifies that the final diagnostic reports the current health response rather than assuming 200. S2b, S6d and S7d address several missing v1 cases.

    Remaining items:

    - An unknown `STALL_MODE` silently behaves as observe. Safe, but log the configuration error.
    - `RDMA_COUNTERS=""` still selects discovery rather than an explicitly empty override. S7d nevertheless exercises the production no-active-rails branch.
    - A held restart lock is logged as `Auto-heal FAILED (exit 1)`, indistinguishable from a starter returning the same status. Distinguish contention from starter failure.
    - `port_xmit_data` deltas are labelled `B` without demonstrated unit conversion. Movement detection is unaffected.
    - The reported request count is captured before the confirmation probe, not necessarily at decision time.

    **Unverified:** test a positive running-count transition from 1 to 2 and back to 1 while both progress fingerprints remain flat. Confirm and document whether the intended policy is simply continuous positive occupancy, as implemented.

## Owner decision

**Step 1 — approve with isolation.** Deploy the shadow observer with independent state and logs, `DRY_RUN=1`, `STALL_MODE=observe`, and reason logging enabled. Keep the production watchdog unchanged.

**Step 2 — conditional approval only after remediation.** Before enabling automatic recovery, require:

1. Post-probe signal revalidation.
2. Shared manual/automatic restart serialization.
3. Strict telemetry validation and verified transport-rail coverage.
4. Representative shadow coverage, including the outstanding concurrency and backpressure tests, with no unexplained false verdicts or persistent telemetry degradation.
5. Explicit owner acceptance of the detection blind spots and recovery latency.

The v1 HOLD was justified because neither decisive live transport-veto evidence nor a real target-wedge detection existed. **V2 supplies both.** The remaining work is principally about ensuring that a correct observation cannot turn into an unnecessary, disruptive restart.

The engine-side follower-link deadline remains the preferred permanent fix.
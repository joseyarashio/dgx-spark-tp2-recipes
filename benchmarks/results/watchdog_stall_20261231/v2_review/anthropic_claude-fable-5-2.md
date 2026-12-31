**ADOPT_WITH_CONDITIONS**

Step 1 (observe) may ship once finding 1 is settled and finding 3 is applied. Step 2 (heal) is not approved by this review and needs findings 2–7 closed. All five v1 blockers that concerned 2c itself are resolved by 4.2–4.4 and the new unit cases. The open issues are mostly in what v2 added around 2c.

**Findings**

1. **Blocker for step 1 – observe mode still changes the live heal paths.** `heal()` and the restart guard are modified for paths 1/2a/2b, so "never restarts, production unchanged" is not accurate.
   - **Lock path unverified.** `RESTART_LOCK` defaults to `dsv41-1214-logs/`, while LOG and STATE live in `dsv41-1017-logs/`. Every test used an overridden lock. If the directory is missing, `flock` fails and every heal on every path fails. Settle: `ls -ld ~/.cache/dsv41-1214-logs && flock -n ~/.cache/dsv41-1214-logs/start-dsv41.lock true; echo $?` as the watchdog user.
   - **Lock may leak.** `flock` without `-o` passes the lock fd to `start-dsv41.sh` and anything it leaves in the background. The first S1 run shows the result of a lingering holder: heal refused. Settle: after one real heal, `lslocks | grep start-dsv41.lock` should show nothing. Use `flock -n -o`.
   - **No real start has run under the new `heal()`.** Every heal PASS used a fake START, and the drill was observe-only. Settle: one G6-style 2a drill with the candidate installed, or ship step 1 with `heal()` byte-identical to production and move locking to step 2.

2. **Should (step 2) – a manual restart is still not serialized.** The lock only covers watchdog heals, which a oneshot timer already prevents from overlapping. The new matcher fixes false skips (S9b) but misses `bash -x start-dsv41.sh`, which `pgrep -f` caught. Fix: take the same lock inside `start-dsv41.sh` (`exec 9>"$RESTART_LOCK"; flock -n 9 || exit 75`). That also removes the acknowledged millisecond race.

3. **Should (step 1) – the shadow exit criterion cannot fail as written.**
   - With the default `DEBUG=0`, healthy exits are silent, so "zero lines" does not show 2c ever ran with requests in flight. Run the shadow with `DEBUG=1`.
   - Require a minimum number of evaluations with `requests_running>0` and a set duration.
   - Count "degraded" lines as failures, and adjudicate each would-heal, since it may be a true wedge.
   - In observe mode a real wedge is still not healed. Whether a WOULD HEAL line alerts anyone is unverified.

4. **Should (step 2) – client churn may veto detection.** The drill had one patient client (298.5 s, no timeout). It is unverified whether an abort or a new admission during a wedge changes `generation_tokens_running` or `prompt_tokens_total`; if so, each run exits "engine counters moved". The rail side looks fine: xmit stayed flat through the probe's admission. Settle: repeat the SIGSTOP drill with one client aborting at 30 s and a new request at 60 s, expecting WOULD HEAL.

5. **Should (step 2) – nothing is rechecked after the 90 s probe.**
   - The heal message claims the signals were flat for the full elapsed time, but they were last read before the probe. If the pair resumes and the probe merely queues past 90 s, the heal fires on stale evidence. Fix: re-read rails and fingerprint after a failed probe and heal only if both are unchanged. The drill shows this would not block a true positive (xmit stayed flat until SIGCONT).
   - Probe latency under full load is unverified. Settle: time the 1-token probe during 8 concurrent streams.
   - What `probe()` counts as an answer when the queue is full is unverified. Settle: `sed -n '/^probe()/,/^}/p' scripts/cluster_watchdog.sh`.

6. **Should (step 2) – the drill covers one wedge shape.** It froze the whole rank1 process, with one request, mid-decode.
   - Unverified shapes: rank1 partly alive (its traffic could draw ACK/NAK transmits from Node 1 and mask the freeze), a wedge during prefill, a wedge with several requests. All fail toward no heal.
   - The 213 s freeze recovered by itself and the victim finished with HTTP 200. Heal mode would have dropped it and added a 136–360 s outage. The owner should explicitly accept about 210 s as the tolerance for a transient stall.

7. **Should (step 2) – threshold evidence is still thin on scale.** There is no slot count and rails are discovered, which is good. But 120 s rests on at most 3 concurrent requests, and the cause of the 2.2 s gap is unknown.
   - The 8-stream capture is not done. Settle: run the 0.2 s sampler under 8 streams including a 400K cold prefill, then document STALL_S as N times the measured maximum gap, with re-measurement on any model or hardware change.
   - Post-start warm-up is unmeasured. Settle: run the sampler from the end of `start-dsv41.sh` through the first request, or skip 2c while rank0's age is below a grace period.

8. **Should – running=0 with waiting>0 still exits silently.** It hits neither 2b nor 2c and is not listed under known limits.

9. **Nits.**
   - A held lock logs "Auto-heal FAILED (exit 1)", the same as a start failure. Use `flock -E` to distinguish.
   - The numeric check rejects exponent notation such as `1.5e+07`, which would leave 2c permanently degraded (safe and logged). Check the `/metrics` format after long uptime.
   - Counter width is unverified. A saturating 32-bit `port_xmit_data` would read flat; the probe gate would catch it.
   - Log the rail list in WOULD HEAL lines; a rail that is DOWN at baseline is dropped silently.

**v1 findings – Fable**

- **F1 resolved.** In 4.3 phase A, 33 of 34 runs exited "rails moved" during a prefill-only 400K with engine counters flat.
- **F2 resolved.** In 4.4 the gauge reached 0 at 35.5 s with the socket unread, and within 4 s of an abort. S1p covers a leaked gauge.
- **F3 resolved for a stopped follower.** In 4.2, `/metrics` answered all 1466 samples, running stayed at 1–2, xmit was flat for 213.8 s, and production was blind. Other shapes are finding 6.
- **F4 resolved.** The probe gate is in place (S1p); see finding 5.
- **F5 resolved.** The counter is dropped; finding 4 is the residue.
- **F6 partly.** Every abort is now logged (S6–S7e); there is no alerting.
- **F7 partly.** The matcher and `flock` are added and the grep is done; manual restarts are unserialized and there is no grace period (findings 1, 2, 7).
- **F8 partly.** See finding 7.
- **F9 resolved.** The QP list shows only tensorfold QPs; the timer match is still a correlation, at low stakes.
- **F10 partly.** The partial wedge is documented and the 510 s latency stated; waiting>0 is not (finding 8).
- **F11 resolved.** S7d, S10 and the new unit cases cover it.

**v1 findings – Astra**

- **A1 resolved.** `curl -sf` plus a complete numeric fingerprint (S6b, S6c, S6d).
- **A2 resolved.** ACTIVE-only rails with a pinned set (S2c, S7b–S7e).
- **A3 partly.** The final-response race test was not run and manual restarts are unserialized (finding 2).
- **A4 partly.** The run with at least 180 s of backpressure was not done. 4.4 and the probe gate limit the consequence.
- **A5 resolved by documentation.** Known limits are stated and the QP check is done.
- **A6 partly.** It logs every run; the three-run test and an alert are absent.
- **A7 resolved.** The window is wall clock (S10: 48 s against 34 s) and `TimeoutStartSec=infinity` is confirmed.
- **A8 resolved.** 4.2 and S2b.
- **A9 resolved.** S11, S11b, S11c and S12.
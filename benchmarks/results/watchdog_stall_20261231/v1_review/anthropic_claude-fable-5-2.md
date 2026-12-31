**HOLD**

The design is sound and deliberately biased toward not healing, but the evidence does not yet exercise the branch that decides, and one client-triggerable false-heal path is untested. Most of the exit tests are cheap DRY_RUN runs.

1. **Blocker – the live test does not show the RoCE check doing the work.** The loop checks engine counters before the rails, and the live workload had decodes running alongside the prefill. `decode_rounds_total` therefore very likely caused each 5.4–5.7 s exit, with the rail comparison never reached. All exits are silent, so the result cannot say which check fired. The 5 s wall time does prove the `-gt 0` parse and the first sysfs read work on p26. To settle: add a per-reason log line, then loop the candidate (DRY_RUN=1, STALL_S=120) through a prefill-only 400K cold prefill (184 s, engine counters flat) and confirm every exit says "rails moved".

2. **Blocker – "running but no TP work" states are not covered, and one is client-triggerable.** The slow-reader test ran 110 s (under STALL_S) and only while the engine was still decoding. It is unverified whether `requests_running` stays above 0 after generation ends while the client holds the socket unread. If it does, one non-reading client causes a 136–360 s outage. The same applies to a leaked `requests_running` gauge after a client abort such as G6's RemoteProtocolError. To settle: rerun the slow reader, hold the connection 300 s past the end of generation, sample `requests_running`, and run the candidate in DRY_RUN. Separately, abort a client mid-stream and check that the gauge returns to 0.

3. **Blocker – no real wedge has been observed, so detection is unproven.** S1 exercises the heal only against fakes. Three premises are unverified:
   - `/metrics` still answers when rank0 is stuck in a collective. G6 recorded only `/health`; if `/metrics` blocks, `curl -m 5` fails and the script exits 0 forever.
   - `requests_running` stays above 0 during the wedge.
   - Node 1 `port_xmit_data` is actually flat, with no retransmits or spin traffic.

   "No safe way to inject" is explained away too quickly, since G6 already accepted a downtime drill. To settle: in a maintenance window, run `docker kill -s STOP <rank1>` mid-decode (the container stays running, so 2a is blind). Sample `/metrics` and the counters at 0.2 s for 180 s and run the candidate in DRY_RUN.

4. **Should – confirm with `probe()` before `heal()`.** After 120 s flat, a healthy engine would answer the existing 1-token probe promptly. Treating a successful probe as "not frozen, log anomaly" turns an inferred signal into a direct one. It covers finding 2 unless every slot is held, and needs no slot count.

5. **Should – `request_latency_seconds_count` may block detection.** If it increments on errored, cancelled or rejected requests, clients timing out and retrying during a wedge will veto the heal indefinitely. To settle: send a cancelled request and a 4xx request and diff the counter. Drop it from the set if it moves.

6. **Should – every abort is silent and fails open.** There is no log line for these cases, and S6/S7 pass with empty logs:
   - `/metrics` fails.
   - A sysfs counter is unreadable.
   - The glob is empty, so 2c is skipped entirely.
   - A metric is renamed or gains labels, so the engine veto vanishes or `r` is empty.

   Log each reason, and alert when `/health` is 200 but `/metrics` is unusable.

7. **Should – the restart guard is weak.** `pgrep -f` matches any command line containing the script name (an editor, a `tail`), and this already produced false skips in the first test run. It misses restarts done any other way and leaves a gap of up to 5 s before `heal()`. Whether `heal()` or `start-dsv41.sh` takes a lock is unverified: `sed -n '/^heal()/,/^}/p' scripts/cluster_watchdog.sh`. Prefer a shared `flock`. A post-start grace period is also unverified: check `requests_running` and the rails during warm-up.

8. **Should – threshold and scale-invariance.** No slot count is assumed, which is good. The 120 s constant rests on two workloads with at most 3 concurrent requests, and the cause of the 2.2 s gap is not identified. To settle: record at 0.2 s under full concurrency and at maximum context. Document STALL_S as "at least N times the measured maximum gap".

9. **Should – the idle blip is attributed by coincidence only.** To settle: compare the watchdog's journal timestamps (`journalctl --user -u <watchdog unit>`) with the sample timestamps. Also check for other RDMA users on the rails with `rdma res show qp`, since any periodic traffic would veto a heal.

10. **Should – remaining gaps to state to the owner.** Running=0 with waiting>0 hits neither 2b nor 2c. A partial wedge, where one request is stuck while others progress, never heals. Worst-case detection is about 7 minutes plus the restart. The engine-side deadline remains the real fix.

11. **Nit – smaller items.**
    - `RDMA_COUNTERS=""` falls back to the glob because of `:-`, so the "no counters" path is untestable.
    - Slow but successful curls can stretch the window to about 240 s.
    - Missing unit cases: running count changes mid-window, progress metrics absent, counters absent at start.
    - Single-rail traffic is fine, since the sum catches any rail.

**Fastest route to adoption:** add reason logging and a 2c-only observe flag, run it in shadow on production, then complete the tests in findings 1–3.
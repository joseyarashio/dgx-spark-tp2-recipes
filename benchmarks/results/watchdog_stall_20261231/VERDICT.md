# Watchdog path 2c (busy-but-frozen) — 2026-12-31

Status: CANDIDATE, not deployed. Production `scripts/cluster_watchdog.sh` unchanged.

- Gap reproduced on production: rank1 SIGSTOP (container stays `running`) mid-decode -> /health 200 every sample,
  requests_running > 0, RoCE xmit flat 213.8 s; production watchdog ran 12:14:00 and took no action.
- Candidate v2 (`scripts/cluster_watchdog.candidate.sh`) with production defaults in observe mode logged
  WOULD HEAL after 120 s flat + failed 90 s probe. After SIGCONT the victim finished 200, RestartCount 0/0.
- False positives: 0 would-heal / 0 anomaly / 0 degraded over 64 live runs (400K prefill-only 186 s, mixed 240K
  prefill + decode + thinking); every exit was "rails moved" or "drained". Unread socket / aborted client drain the gauge.
- Unit: 26 fake-engine scenarios pass (S1 on rerun; first S1 refused because a stale test lock was held).
- Review v1: Fable 5.2 HOLD, Astra 6.3 HOLD. Review v2: both ADOPT_WITH_CONDITIONS for an isolated observe-only
  shadow; heal mode NOT approved yet.
- Before heal mode: re-check rails/fingerprint/running after the failed probe; same lock inside start-dsv41.sh
  (flock -o); stricter numeric/HTTP/rail-coverage validation; 8-stream + sustained-backpressure capture; drill with
  client churn; post-start grace; owner accepts ~8.5 min worst-case detection and the blind spots.

## Shadow deployment (2026-12-31 15:14)
- Candidate gained `SHADOW=1`: skips paths 1/2a/2b, forces DRY_RUN=1 + STALL_MODE=observe. Isolation test
  (`shadow_test.sh`): every path that heals in normal mode ran the starter 0 times and wrote no state in shadow
  mode, including with STALL_MODE=heal DRY_RUN=0 in the env. Unit regression v3: 26/26 PASS + S13/S14 OK.
- Units `systemd/spark-dsv41-watchdog-shadow.{service,timer}` (every 1 min), log
  `~/.cache/dsv41-1214-logs/watchdog_shadow.log` (idle runs not logged). First live busy run: "rails moved after 5s".
- Alert: Hermes cron `watchdog-2c-shadow-alert` (hourly, script-only, silent unless WOULD HEAL / anomaly / degraded /
  config lines or the timer stops). Weekly review: cron `watchdog-2c-shadow-weekly` 2027-01-07 15:30.
- Summary: `scripts/watchdog_shadow_summary.py` (CLEAN needs >= 500 busy evaluations and 0 bad lines).
- Production watchdog unchanged (md5 ab946452).

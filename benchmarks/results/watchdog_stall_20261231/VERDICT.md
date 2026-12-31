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

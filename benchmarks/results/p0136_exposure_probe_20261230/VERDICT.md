# Mia patch 0136 (DSML unoffered tool calls) — local exposure probe, 2026-12-30

Served: out.p26 (TensorFold-p20 @ 5e2053e74a, tag dgx-spark-tp2-p26-recallfix). Read-only, via :8889, 14 requests, idle window (0 active / 0 waiting).

## Reproduction (probe.py, rows.json)
- continue_no_tools (tool-call history, tools[] omitted): 4/4 leak raw DSML into content, finish=stop (stream and non-stream, effort none/high). Bug reproduces locally.
- mcp_in_system (tools only described in system text): 2/4 leak (effort=none). The leaked block is malformed (`name="m\ncp_read"`, mixed closers) — 0136 rejects malformed DSML, so this shape would still leak after 0136.
- compress_summary (summary of a tool-heavy history): 0/4.
- plain_control: 0/2.

## Real-traffic exposure (proxy audit, 30 d, non-127.0.0.1)
- No-tools external requests: 2,788; 2,769 are 2-message (system+user) requests, 97% from fdmonitor (100.87.189.81); 0 carry tool history (hist_reasoning_msgs=0 for all).
- DSML leaks in external traffic: 0 / 6,389.
- All 206 historical leaks are 127.0.0.1 harness rows: run_omni_scenario_1h.py M4 (tool_choice none ×5 tools, max_tokens 3000), M4b (thinking_budget 0/1024, max_tokens 4096) and S4 (no tools, 12K/22K code corpus, max_tokens 256/384/512).
- Hermes main/compression/aux models run on cloud OpenCodex; local 8889 is only the 3rd fallback.

## Verdict: WATCH (do not port now)
The defect is real, but no production client sends the triggering shape. Porting is a rebase (6 of 11 files absent, depends on Mia #272/#296 suppress_tools/cutProse) and ashhart #12583/#12565/#12571 are still moving on the same files.
Re-open when: (a) any external audit row has dsml_in_content=true, or (b) ashhart merges its DSML series (cherry-pick from upstream instead of Mia's series).

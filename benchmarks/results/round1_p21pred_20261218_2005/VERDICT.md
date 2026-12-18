# Round 1 verdict: p21pred (OpenAI prediction copy drafts) — REVERTED to p20

- Exactness: PASS. pred probe 36/36 same token_sha (base/exact/half/nodraft); decode sweep 27/27 same sha as p20.
- Gain: only when the prediction is the exact reply AND not in the prompt: 113.3 -> 131.1 tok/s (+15.8%).
  Half-wrong prediction 113.2 (no gain). Toolkit pred_edit 122.6 -> 122.3 (prompt already holds the code; copy cap 5/round).
  Production clients sending `prediction`: 0 rows in the proxy audit log.
- Full regression (OmniScenario-1h on p21): hard gates all pass (5xx 0, S1 tools 118/118, P0 41/41, needle 252K found,
  30q bank 28/30 with the same two misses as every 1214 run: math_1_mod, mmlu_6_calc_circuit; crash 0, OOM 0, swap delta 0).
- Decode gate: FAIL on c4_agg, twice: 140.03 (reps 140.0/134.9/140.0) and recheck 141.57, need 142.34.
  Same-session p20 control: 150.93 (147.5/150.9/152.8). c2 and c8 parity, sweep greedy parity.
- Rule "不進則退": no gain for real traffic + c4 below gate twice -> reverted. rank0.sh restored from rank0.sh.p20,
  live md5 f0bf180b, watchdog timer active. p21pred rank0.sh kept as ~/.cache/dsv41-1214-logs/rank0.sh.p21pred-reverted.
- Next: the c4 drop is not explained (the code path without `prediction` should be identical); not chased further since the
  feature is dropped. Copy-window widening (6 -> 16) is the lever for history/pred edit speed.

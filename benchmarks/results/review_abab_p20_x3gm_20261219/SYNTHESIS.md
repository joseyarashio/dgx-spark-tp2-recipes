# ABAB p20 vs p22-x3gm: review synthesis (2026-12-19 19:30)

Verdict: HOLD (no release). Opus 5.5 and Astra both said hold. ABAB auto-verdict KEEP stands only for its predeclared scope.

Accepted from reviews:
- Idle decode: no binary effect detectable. C4 pairs r2/r1 +2.2%, r4/r3 -0.4%; C8 +0.6% / -0.4%. Period drift (p20 r1->r3 +4.2%) exceeds the binary effect. The in-run (under load) C4/C8 question has no same-state p20 control yet.
- Needle cold TTFT: x3gm faster in both pairs (-6.7%, -11.2%), n=2 per binary.
- DSML rule passed vacuously (0/240 per binary); probe did not reproduce the leak condition.
- Operator errors retracted: "141.97 inside r1 rep range" (it is below 142.1); "r4 lowest clock share but highest C4" (r3 p20 148.99 is highest); clock share covers the whole arm, not the gate window.
- Control count corrected: the earlier "1214-on-p20 10/220" included round1 b_p21 (p21pred binary 701e6eff, 5/58). True 1214-on-p20 S4: 5/56 + 0/54 + 0/52 = 5/162. 1017 checkpoint on p20: 5/59, 1/58.

Checks run after review (operator):
- 0a probe miscounting: tool_calls>0 = 0 in all 4 probe arms; short-stop rows 1-5 per arm, none with DSML. Probe did not miss leaks.
- 0b request injection: in p22 fullreg, 7 (effort, prompt_tokens) groups contain both leaking and non-leaking rows with identical prompt_tokens -> no extra tokens injected into leaking requests.
- 0d production rate (proxy audit completions.jsonl, dsml_in_content):
  external no-tools on 1214-p20 12-15..12-18: 0/1460; on x3gm since 04:56: 1 request only (weekend) -> no production evidence for x3gm.
  local (benchmarks) no-tools: p20 18/3104 (0.58%), x3gm 33/2374 (1.39%).
Open: canary tool name (cross-request contamination vs model habit), leaking-request replay, full-scenario reproducer ABAB with Imprint snapshot restore, in-load C4/C8 control, 30q same-session p20 control, governor thermal-zone PANIC.

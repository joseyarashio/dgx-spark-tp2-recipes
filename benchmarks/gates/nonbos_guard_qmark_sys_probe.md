# TF_DS_NON_BOS_GUARD — q_mark side effect with a system prompt (2026-12-24, committed before the run)

Question (Johnny): with the guard on, a bare "?" (no system prompt) got a Chinese reply 8/8 (OFF 1/8). Does that still
happen when an English system prompt is present, as with real agents?

Probe: `run_nonbos_qmark_probe.py` (:8888, 8 seeds at T 0.30 + greedy, thinking off unless named):
q_nosys (repro), q_sys_general, q_sys_agent, q_sys_general_think, one_sys_general, q_multiturn_en (English history,
then "?"), hi_sys_general (control). Flag: lang_cjk = CJK characters in content.

Arms (runner `run_nonbos_qmark.sh`): A1 p26 served (no restart) -> B p27 guard ON (own empty scratch learn dir)
-> A2 p26 restored. p26 is the OFF control: p27 OFF is token-identical to p26 (exactness 5/5 in every OFF arm of
ABBA and the replay). Hard gates: B live md5 b375a3d6/f386f55d and `non-bos guard: on` on both ranks; final live
2534a882/79a3e243 and rank0.sh cmp-identical to the served copy.

Reading (report only; no release gate changes):
- q_nosys must reproduce (ON lang_cjk >= 6/8) or the probe is NOT_SENSITIVE.
- For each system-prompt case: ON lang_cjk vs the A1/A2 counts. "Side effect remains with a system prompt" if ON
  is above both A arms by >= 3/8 on any of q_sys_general, q_sys_agent, q_multiturn_en; otherwise "not seen with a
  system prompt" (n=8 per case, stated as such).
- hi_sys_general must stay English in all arms.

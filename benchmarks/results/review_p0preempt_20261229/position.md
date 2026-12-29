# Operator position (to be challenged)
1. The burst2 hard-gate failures (~14% of runs) are a proxy admission bug, not an engine or driver effect: P0 and P1 share
   the 2 reserved queue spots, and a full queue fast-fails P0 like any other priority.
2. Queue preemption on P0 arrival (evict newest lowest-priority waiter, never a P0) is the smallest change that makes
   "P0 is never rejected while a non-P0 waits in the queue" true. Alternatives considered and rejected: (a) reserve spots
   for P0 only (K=2 for P0) — shrinks P1 queue room and still fails when >K P0 arrive; (b) larger queue_buffer — moves
   the limit, does not change the rule, and longer queues raise 25 s timeout 429s; (c) evicting a running request — kills
   paid-for prefill, not acceptable.
3. Victim choice (highest raw priority number, newest enqueue first) minimises lost waiting time, and ignores the aging /
   warm-cache effective priority on purpose: raw priority is the client's declared intent.
4. Cost is bounded: at most one non-P0 waiter per P0 that meets a full queue; the victim gets the same 429 it would have
   got by arriving a moment later. In production external P0 never met a full queue, so expected real-traffic cost is ~0.
5. The stage plan (proxy-only restart, offline checks, 3 burst2 main-only runs, one no-restart full regression,
   automatic restore on any hard gate) is enough to decide keep/revert; the benefit is gate stability, not a client SLA.

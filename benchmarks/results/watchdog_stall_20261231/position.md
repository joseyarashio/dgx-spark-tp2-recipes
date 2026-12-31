# Operator position (v2, after your HOLD on v1)
Adopt path 2c v2 in two steps: (1) deploy now in STALL_MODE=observe (logs "WOULD HEAL", never restarts) for a shadow period; (2) switch to STALL_MODE=heal on owner decision after the shadow log shows zero would-heal/anomaly lines on real traffic. Production watchdog still unchanged.

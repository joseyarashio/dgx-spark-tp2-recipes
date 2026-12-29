#!/bin/bash
# Stage k1028: kernel 7.0.0-1019 -> 7.0.0-1028-nvidia and NVIDIA 580.178.04 -> 580.196.11 (Ubuntu noble-updates)
# on both nodes, for CVE-2026-99284 (skb_zerocopy LPE, fixed in linux-nvidia-7.0 7.0.0-1028.29~24.04.1) and
# CVE-2026-65152 (NVIDIA bulletin 5950, R580 < 580.196.11).
# Phase 1 (this script, serving stays up until the reboot): download, install Node2 then Node1, verify the 1028
# module is 580.196.11 and GRUB entry 0 is 1028 with 1019 still listed, write the new freeze, arm
# post_reboot_verify + run_k1028_postboot.sh, wait for a quiet window, reboot Node2 then Node1.
# Any failure before the reboot: rollback.sh on both nodes (still running 1019), restore freeze, restart watchdog.
set -u
H=/home/joseyarashio
B=$H/dgx-spark-tp2-recipes/benchmarks
ST=$H/.cache/k1028-upgrade
A=$H/archives/driver-580.178.04-k1019
W=joseyarashio@10.100.184.1
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10"
OUT=$B/results/k1028_upgrade_$(date +%Y%m%d_%H%M)
mkdir -p "$OUT" "$ST"; echo "$OUT" > "$ST/OUT"
log() { echo "$(date '+%F %T') $*" | tee -a "$OUT/runner.log"; }
both() { log "[n1] $1"; bash -c "$1" >> "$OUT/n1.log" 2>&1; r1=$?; log "[n2] $1"; $SSH $W "$1" >> "$OUT/n2.log" 2>&1 < /dev/null; r2=$?; log "rc n1=$r1 n2=$r2"; [ $r1 = 0 ] && [ $r2 = 0 ]; }
fail() {
  log "FAIL before reboot: $*; rolling back both nodes (still on 1019)"
  G="[ -f $ST/grub.default.bak ] && sudo -n cp $ST/grub.default.bak /etc/default/grub && sudo -n update-grub; sudo -n grub-editenv - unset next_entry"
  $SSH $W "$G" >> "$OUT/n2.log" 2>&1 < /dev/null; bash -c "$G" >> "$OUT/n1.log" 2>&1
  $SSH $W "bash $A/rollback.sh" >> "$OUT/n2.log" 2>&1 < /dev/null; log "n2 rollback rc=$?"
  bash $A/rollback.sh >> "$OUT/n1.log" 2>&1; log "n1 rollback rc=$?"
  rm -f "$ST/POSTBOOT_ARMED"
  systemctl --user start spark-dsv41-cluster.timer
  log "ROLLBACK (pre-reboot) done; driver n1 $(modinfo -k 7.0.0-1019-nvidia -F version nvidia 2>&1) n2 $($SSH $W 'modinfo -k 7.0.0-1019-nvidia -F version nvidia' 2>&1 < /dev/null)"
  touch "$OUT/DONE"; [ -n "${JOB:-}" ] && $H/.local/bin/hermes cron run "$JOB" >> "$OUT/runner.log" 2>&1
  exit 1
}

log "=== k1028 stage start; n1 $(uname -r) $(nvidia-smi --query-gpu=driver_version --format=csv,noheader); n2 $($SSH $W 'uname -r; nvidia-smi --query-gpu=driver_version --format=csv,noheader' < /dev/null | tr '\n' ' '); model $(curl -s -m5 localhost:8888/v1/models | grep -o 'DeepSeek[^\"]*' | head -1) ==="
# 0. backups on both nodes: old freeze into the dpkg-repack archive, rollback kit to Node2
sudo -n cp /etc/apt/preferences.d/99-spark-tp2-freeze $A/99-spark-tp2-freeze.k1019 && sudo -n chown joseyarashio: $A/99-spark-tp2-freeze.k1019
scp -q $A/rollback.sh $A/ROLLBACK.md $A/99-spark-tp2-freeze.k1019 $W:$A/ || fail "scp rollback kit"
$SSH $W "cd $A && sha256sum -c --quiet SHA256SUMS" < /dev/null >> "$OUT/n2.log" 2>&1 || fail "n2 archive sha"
(cd $A && sha256sum -c --quiet SHA256SUMS) >> "$OUT/n1.log" 2>&1 || fail "n1 archive sha"
V=580.196.11-0ubuntu0.24.04.1
PK="$(dpkg -l | awk '/^ii/ && $3 ~ /580.178.04/ {sub(":arm64","",$2); print $2}' | grep -v firmware | sed "s/\$/=$V/" | tr '\n' ' ')"
ARGS="$PK nvidia-firmware-580-580.196.11=$V linux-nvidia-hwe-24.04 linux-image-nvidia-hwe-24.04 linux-headers-nvidia-hwe-24.04 linux-tools-nvidia-hwe-24.04 linux-modules-nvidia-580-open-nvidia-hwe-24.04 linux-modules-nvidia-580-open-7.0.0-1019-nvidia-"
echo "$ARGS" > "$ST/args"; scp -q "$ST/args" $W:$ST/args 2>/dev/null || { $SSH $W "mkdir -p $ST" < /dev/null; scp -q "$ST/args" $W:$ST/args; }
PREP="mkdir -p $ST/pref && rm -f $ST/pref/* && for f in /etc/apt/preferences.d/*; do [ \$(basename \$f) = 99-spark-tp2-freeze ] || cp \$f $ST/pref/; done"
APT="sudo -n DEBIAN_FRONTEND=noninteractive apt-get -y -q --allow-change-held-packages -o Dir::Etc::PreferencesParts=$ST/pref -o Dpkg::Options::=--force-confold"
both "$PREP" || fail "pref dir"
# 1. simulate and assert the plan (no other removals than the 1019 nvidia module package)
both "$APT -s install \$(cat $ST/args) > $ST/sim.txt 2>&1; grep -E '^Remv' $ST/sim.txt; ! grep -E '^Remv' $ST/sim.txt | grep -qv linux-modules-nvidia-580-open-7.0.0-1019-nvidia && grep -q '^Inst linux-modules-nvidia-580-open-7.0.0-1028-nvidia' $ST/sim.txt" || fail "simulation plan differs"
# 2. download while serving
both "$APT install --download-only \$(cat $ST/args)" || fail "download"
log "download done; serving still up"
# containers with no restart policy that are running now (restarted by the postboot runner for baseline parity)
docker ps --format '{{.Names}}' | while read c; do [ "$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' $c)" = no ] && echo $c; done > $ST/containers_n1.txt
$SSH $W "docker ps --format '{{.Names}}' | while read c; do [ \"\$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' \$c)\" = no ] && echo \$c; done" < /dev/null > $ST/containers_n2.txt
log "no-restart-policy containers: n1 $(tr '\n' ' ' < $ST/containers_n1.txt)| n2 $(tr '\n' ' ' < $ST/containers_n2.txt)"
# 3. install right after a quiet window, then reboot without a second wait: once the 580.196.11 userspace is in,
#    new NVML clients (nvidia-smi, the MS-DTC governor) get a driver/library mismatch until the reboot. The running
#    engine keeps its mapped 580.178.04 libraries and the loaded 1019 module.
for i in 1 2 3; do bash $H/.cache/round2-profile/quiet.sh | tail -1 | tee -a "$OUT/runner.log" | grep -q QUIET && break; done
systemctl --user stop spark-dsv41-cluster.timer
log "[n2] install"; $SSH $W "$APT install \$(cat $ST/args)" >> "$OUT/n2.log" 2>&1 < /dev/null; r=$?; log "n2 install rc=$r"; [ $r = 0 ] || fail "n2 install"
log "[n1] install"; bash -c "$APT install \$(cat $ST/args)" >> "$OUT/n1.log" 2>&1; r=$?; log "n1 install rc=$r"; [ $r = 0 ] || fail "n1 install"
# 4. verify on both nodes before any reboot
CHK='set -e; v=$(modinfo -k 7.0.0-1028-nvidia -F version nvidia); echo "1028 nvidia.ko $v"; [ "$v" = 580.196.11 ]; ls /boot/vmlinuz-7.0.0-1028-nvidia /boot/initrd.img-7.0.0-1028-nvidia; first=$(sudo -n awk "/^[[:space:]]*linux[[:space:]]/{print \$2; exit}" /boot/grub/grub.cfg); echo "grub first: $first"; [ "$first" = /boot/vmlinuz-7.0.0-1028-nvidia ]; sudo -n grep -q "gnulinux-7.0.0-1019-nvidia-advanced" /boot/grub/grub.cfg; echo "1019 entry kept"; ls /lib/modules/7.0.0-1028-nvidia/kernel/drivers/infiniband/hw/mlx5/mlx5_ib.ko* >/dev/null; dpkg -l | awk "/^ii/ && /580/ {print \$2, \$3}" | grep -v 580.196.11 | grep -v firmware-580-580 || true; dpkg --audit'
both "$CHK" || fail "post-install verify"
tail -n 40 "$OUT/n1.log" | grep -E "1028 nvidia|grub first|1019 entry" | sed 's/^/n1 /' | tee -a "$OUT/runner.log"
tail -n 40 "$OUT/n2.log" | grep -E "1028 nvidia|grub first|1019 entry" | sed 's/^/n2 /' | tee -a "$OUT/runner.log"
# 4b. GRUB one-shot: default stays 1019 (saved_entry), next boot only = 1028 (grub-reboot). If 1028 hangs, a power
#     cycle boots 1019 (no GPU module, but SSH up for rollback.sh). The postboot runner restores GRUB_DEFAULT=0.
U=9f3cd4b6-f34e-435e-9fcf-ed7861f7cf99
ID19="gnulinux-advanced-$U>gnulinux-7.0.0-1019-nvidia-advanced-$U"; ID28="gnulinux-advanced-$U>gnulinux-7.0.0-1028-nvidia-advanced-$U"
both "sudo -n grep -q 'gnulinux-7.0.0-1028-nvidia-advanced-$U' /boot/grub/grub.cfg && cp /etc/default/grub $ST/grub.default.bak && sudo -n sed -i 's|^GRUB_DEFAULT=.*|GRUB_DEFAULT=saved|' /etc/default/grub && sudo -n update-grub && sudo -n grub-set-default '$ID19' && sudo -n grub-reboot '$ID28' && sudo -n grub-editenv list" || fail "grub one-shot"
tail -n 3 "$OUT/n1.log" | sed 's/^/n1 grubenv /' | tee -a "$OUT/runner.log"; tail -n 3 "$OUT/n2.log" | sed 's/^/n2 grubenv /' | tee -a "$OUT/runner.log"
# 5. new freeze: kernel 1028 + 580.196.11 (1019 stays installed as fallback image)
cat > "$ST/99-spark-tp2-freeze" <<'EOF'
# DGX Spark TP2 freeze (2026-12-29, Hermes, stage k1028). Kernel 7.0.0-1028 + driver 580.196.11 (CVE-2026-99284 / CVE-2026-65152).
# Previous freeze (1019 + 580.178.04): ~/archives/driver-580.178.04-k1019/99-spark-tp2-freeze.k1019. Remove this file to lift the freeze.
Package: /^linux-(image|modules|modules-extra|headers|tools|buildinfo)-(6\.8\.|7\.0\.0-102[0-7]|7\.0\.0-1029|7\.0\.0-10[3-9][0-9]|7\.0\.0-1[1-9][0-9][0-9]|7\.[1-9]|[89]\.)/
Pin: version *
Pin-Priority: -1

Package: *580*
Pin: version 580.196.11-0ubuntu0.24.04.1
Pin-Priority: 1001
EOF
scp -q "$ST/99-spark-tp2-freeze" $W:$ST/99-spark-tp2-freeze
both "sudo -n cp $ST/99-spark-tp2-freeze /etc/apt/preferences.d/99-spark-tp2-freeze && sudo -n apt-get -s -q dist-upgrade 2>/dev/null | grep -E '^(Inst|Remv)' | grep -E 'linux-(image|modules)|580' || true" || fail "freeze write"
# 6. arm boot-time checks
python3 $H/dgx-spark-tp2-recipes/scripts/post_reboot_verify.py arm > "$OUT/arm.json" 2>&1 || fail "post_reboot_verify arm"
mkdir -p $H/.config/systemd/user
cat > $H/.config/systemd/user/spark-k1028-postboot.service <<EOF
[Unit]
Description=k1028 stage: post-boot check, auto-rollback on hard failure, then full regression
ConditionPathExists=$ST/POSTBOOT_ARMED
After=network-online.target
[Service]
Type=oneshot
Environment=JOB=${JOB:-}
ExecStart=/bin/bash $B/run_k1028_postboot.sh
TimeoutStartSec=6h
TasksMax=512
MemoryMax=6G
[Install]
WantedBy=default.target
EOF
systemctl --user daemon-reload && systemctl --user enable spark-k1028-postboot.service >> "$OUT/runner.log" 2>&1 || fail "postboot unit"
echo "$OUT" > "$ST/POSTBOOT_ARMED"
log "armed post_reboot_verify + spark-k1028-postboot"
log "pre-reboot: $(free -g | awk '/Mem/{print "n1 avail "$7" GiB"}'); rebooting Node2 then Node1"
sync; $SSH $W "sync; sudo -n systemctl reboot" < /dev/null >> "$OUT/runner.log" 2>&1
sleep 5; log "REBOOT issued"
sudo -n systemctl reboot

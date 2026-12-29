#!/bin/bash
# Roll THIS node back to kernel 7.0.0-1019-nvidia + NVIDIA driver 580.178.04 (the pre-2026-12-29 TP2 freeze).
# Usage: bash rollback.sh --simulate   (apt -s only, changes nothing)
#        bash rollback.sh              (downgrade driver from the dpkg-repack archive, restore the old freeze,
#                                       and if the running kernel is 1028 make GRUB boot 1019 next; then reboot by hand)
# Run on each node separately (Node2: ssh joseyarashio@10.100.184.1 bash ~/archives/driver-580.178.04-k1019/rollback.sh).
set -eu
A=/home/joseyarashio/archives/driver-580.178.04-k1019
P=/home/joseyarashio/.cache/k1028-upgrade/pref-nofreeze
mkdir -p "$P"; rm -f "$P"/*
for f in /etc/apt/preferences.d/*; do [ "$(basename "$f")" = 99-spark-tp2-freeze ] || cp "$f" "$P/"; done
S=""; [ "${1:-}" = --simulate ] && S="-s"
RM=""; dpkg -s linux-modules-nvidia-580-open-7.0.0-1028-nvidia >/dev/null 2>&1 && RM="linux-modules-nvidia-580-open-7.0.0-1028-nvidia-"
sudo -n DEBIAN_FRONTEND=noninteractive apt-get $S install -y -q --allow-downgrades --allow-change-held-packages \
  -o Dir::Etc::PreferencesParts="$P" -o Dpkg::Options::=--force-confold "$A"/*.deb $RM
[ -n "$S" ] && exit 0
sudo -n cp "$A/99-spark-tp2-freeze.k1019" /etc/apt/preferences.d/99-spark-tp2-freeze
echo "driver now: $(modinfo -k 7.0.0-1019-nvidia -F version nvidia)"
if [ -e /boot/vmlinuz-7.0.0-1028-nvidia ]; then
  # the 1028 image stays installed but has no GPU module after this rollback: never boot it by default
  ID='gnulinux-advanced-9f3cd4b6-f34e-435e-9fcf-ed7861f7cf99>gnulinux-7.0.0-1019-nvidia-advanced-9f3cd4b6-f34e-435e-9fcf-ed7861f7cf99'
  sudo -n cp /etc/default/grub /etc/default/grub.bak.k1028-rollback
  sudo -n sed -i "s|^GRUB_DEFAULT=.*|GRUB_DEFAULT=\"$ID\"|" /etc/default/grub
  sudo -n update-grub
  sudo -n grub-editenv - unset next_entry || true
  echo "GRUB default -> 7.0.0-1019-nvidia (running $(uname -r)). Reboot this node if it is not on 1019: sudo systemctl reboot"
fi

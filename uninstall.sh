#!/bin/bash
# Removes the touchscreen fix (all versions).
[ "$(id -u)" = 0 ] || { echo "Please run with sudo"; exit 1; }
N=terra-touch-power
if [ -d /sys/module/terra_touch_power ]; then modprobe -r terra_touch_power; fi
for d in /var/lib/dkms/"$N"/[0-9]*; do
  [ -d "$d" ] || continue
  dkms remove "$N/$(basename "$d")" --all || exit 1
done
rm -rf /usr/src/"$N"-[0-9]*
echo "Removed. The touchscreen stops working after the next reboot."
echo "The Secure Boot key stays enrolled. If no other DKMS module uses it:"
echo "  sudo mokutil --delete /var/lib/shim-signed/mok/MOK.der"

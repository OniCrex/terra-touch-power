#!/bin/bash
# Installs the touchscreen fix as a signed DKMS module (Ubuntu). Secure Boot stays enabled.
set -e
[ "$(id -u)" = 0 ] || { echo "Please run with sudo"; exit 1; }
cd "$(dirname "$0")"
N=terra-touch-power
V=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' dkms.conf)
MOK=/var/lib/shim-signed/mok/MOK.der

if [ "$(cat /sys/class/dmi/id/sys_vendor)" != "Wortmann_AG" ] ||
   [ "$(cat /sys/class/dmi/id/board_name)" != "TN5-133MC2-YD" ]; then
  echo "This fix only supports Wortmann boards TN5-133MC2-YD."; exit 1
fi
command -v apt-get >/dev/null || { echo "This script needs Ubuntu (apt)."; exit 1; }

echo "== 1/3 Installing DKMS"
apt-get install -y dkms mokutil "linux-headers-$(uname -r)"

SB=
if mokutil --sb-state 2>/dev/null | grep -q 'SecureBoot enabled'; then SB=1; fi
if [ -n "$SB" ] && [ ! -e "$MOK" ]; then update-secureboot-policy --new-key; fi

echo "== 2/3 Building and installing the module"
# Remove every older version first: two versions would install the same file.
for d in /var/lib/dkms/"$N"/[0-9]*; do
  [ -d "$d" ] || continue
  dkms remove "$N/$(basename "$d")" --all
done
rm -rf /usr/src/"$N"-[0-9]*
install -d "/usr/src/$N-$V"
install -m644 terra_touch_power.c Makefile dkms.conf "/usr/src/$N-$V/"
dkms install "$N/$V"

echo "== 3/3 Activating"
if [ -z "$SB" ] || mokutil --test-key "$MOK" 2>/dev/null | grep -q 'already enrolled'; then
  # Unload an older version, otherwise modprobe would silently keep it.
  if [ -d /sys/module/terra_touch_power ]; then modprobe -r terra_touch_power; fi
  modprobe terra_touch_power
  echo "DONE - test the touchscreen"
else
  echo "Choose a one-time password (8-16 characters, a-z only; avoid y and z)."
  mokutil --timeout -1 || true   # let the blue MOK menu wait instead of vanishing after 10 s
  until mokutil --import "$MOK"; do
    read -rp "That did not work. Press Enter to try again (Ctrl+C to abort) " || exit 1
  done
  echo "DONE - reboot now: Enroll MOK > Continue > Yes > password > Reboot"
fi

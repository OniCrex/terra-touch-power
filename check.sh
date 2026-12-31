#!/bin/bash
# Read-only check: is this laptop affected, and is the fix active?
echo "Vendor:  $(cat /sys/class/dmi/id/sys_vendor)"
echo "Board:   $(cat /sys/class/dmi/id/board_name)"
D=/sys/bus/i2c/devices/i2c-GXTP7385:00
if [ -e "$D" ]; then
  if [ -e "$D/driver" ]; then echo "Touch:   GXTP7385 found, driver bound"
  else echo "Touch:   GXTP7385 found, NO driver bound"; fi
else
  echo "Touch:   GXTP7385 not found"
fi
found=
for d in $(find /sys/devices -type d -name 'LNXPOWER*'); do
  [ "$(cat "$d/path" 2>/dev/null)" = '\_SB_.PC00.I2C1.PXTC' ] || continue
  found=1; echo "Power:   $(cat "$d/status") (1 = on, 0 = off)"
done
[ -n "$found" ] || echo "Power:   resource I2C1.PXTC not found"
if [ -d /sys/module/terra_touch_power ]; then echo "Module:  loaded"; else echo "Module:  not loaded"; fi

#!/bin/bash
# Tests whether the touchscreen really reports touches (made with AI, see README).
# Usage: sudo bash tests/test.sh [touch|coldstart|wake|suspend|all]
M=terra_touch_power
DEV=i2c-GXTP7385:00
DRV=/sys/bus/i2c/drivers/i2c_hid_acpi
TOUCHPAD=/sys/bus/i2c/devices/i2c-SYNA3602:00/power/wakeup
PARAM=/sys/module/$M/parameters/touch_wake
ALARM=/sys/class/rtc/rtc0/wakealarm
MOK=/var/lib/shim-signed/mok/MOK
HERE=$(cd "$(dirname "$0")" && pwd)

usage() { sed -n '2,3s/^# //p' "$HERE/$(basename "$0")"; exit 2; }
die() { echo "ERROR: $*"; exit 1; }
MODE=${1:-touch}
case "$MODE" in touch|coldstart|wake|suspend|all) ;; *) usage ;; esac
[ "$(id -u)" = 0 ] || die "please run with sudo"
[ "$(cat /sys/class/dmi/id/board_name)" = TN5-133MC2-YD ] || die "this laptop is not supported"
[ -d /sys/module/$M ] || die "module $M is not loaded, run install.sh first"
exec 9>/run/terra-touch-test.lock
flock -n 9 || die "another test is already running"

POWER=
for p in $(find /sys/devices -path '*LNXPOWER*' -name path); do
  [ "$(cat "$p")" != '\_SB_.PC00.I2C1.PXTC' ] || POWER=$(dirname "$p")/status
done
[ -n "$POWER" ] || die "touchscreen power resource not found"

FAILS=0
TMP=$(mktemp -d)
OLD_PAD=$(cat $TOUCHPAD 2>/dev/null)
OLD_WAKE=$(cat $PARAM)
cleanup() {
  [ -d /sys/module/$M ] || modprobe $M
  [ -z "$OLD_PAD" ] || echo "$OLD_PAD" > $TOUCHPAD
  echo "$OLD_WAKE" > $PARAM
  echo 0 > $ALARM
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; FAILS=$((FAILS + 1)); }

# Number of interrupts of the touchscreen: only rises when it reports touches.
signals() {
  awk 'NR == 1 { n = NF } /GXTP7385/ { for (i = 2; i <= n + 1; i++) s += $i } END { print s + 0 }' /proc/interrupts
}

# Waits up to 15 s until touches arrive. $1 = name of the test
expect_touch() {
  local start now i
  echo ">>> Swipe on the TOUCHSCREEN now, until the next line appears!"
  start=$(signals)
  for i in $(seq 150); do
    now=$(signals)
    if [ $((now - start)) -gt 20 ]; then pass "$1: touches arrive"; return; fi
    sleep 0.1
  done
  fail "$1: only $((now - start)) signals in 15 s"
}

test_touch() { echo; echo "== Touch"; expect_touch "touch"; }

test_coldstart() {
  local n
  echo; echo "== Cold start (3 rounds): power off, power on, reconnect"
  cp "$HERE/touch_off_test.c" "$HERE/Makefile" "$TMP/"
  make -C "/lib/modules/$(uname -r)/build" M="$TMP" modules > "$TMP/build.log" 2>&1 ||
    { cat "$TMP/build.log"; fail "could not build the test helper"; return; }
  if [ -e $MOK.priv ]; then
    kmodsign sha512 $MOK.priv $MOK.der "$TMP/touch_off_test.ko" ||
      { fail "could not sign the test helper"; return; }
  fi
  for n in 1 2 3; do
    modprobe -r $M
    [ ! -e /sys/bus/i2c/devices/$DEV/driver ] || echo $DEV > $DRV/unbind
    insmod "$TMP/touch_off_test.ko" 2> "$TMP/insmod.log"   # always "fails", see touch_off_test.c
    if [ "$(cat "$POWER")" != 0 ]; then
      cat "$TMP/insmod.log"; fail "cold start $n: could not switch the power off"
      modprobe $M; continue
    fi
    sleep 1.2
    modprobe $M
    sleep 0.7
    expect_touch "cold start $n"
  done
}

# $1 = seconds until the timer wakes the laptop. Sets SLEPT and WAKER.
do_suspend() {
  local t irq
  sleep 4
  echo 0 > $ALARM
  rtcwake -m no -s "$1" > /dev/null
  t=$(date +%s)
  echo freeze > /sys/power/state || { SLEPT=0; WAKER="suspend failed"; return; }
  SLEPT=$(($(date +%s) - t))
  irq=$(cat /sys/power/pm_wakeup_irq 2>/dev/null)
  WAKER=$(cat "/sys/kernel/irq/$irq/actions" 2>/dev/null)
  sleep 2   # the module restarts the controller
}

test_wake() {
  local n
  echo; echo "== Wake by touch (2 rounds). Keep the lid open, do not use keyboard or touchpad."
  echo Y > $PARAM
  [ -z "$OLD_PAD" ] || echo disabled > $TOUCHPAD
  for n in 1 2; do
    echo; echo ">>> Suspend in 4 s. When the screen is black: wait 3 s, then tap the TOUCHSCREEN."
    do_suspend 25
    # The touchscreen interrupt arrives through the GPIO controller (INT34C5).
    case "$WAKER" in
      INT34C5*|GXTP7385*) pass "wake $n: woken by touch after $SLEPT s" ;;
      *) fail "wake $n: woken after $SLEPT s by '${WAKER:-unknown}', not by touch" ;;
    esac
    expect_touch "after wake $n"
  done
  [ -z "$OLD_PAD" ] || echo "$OLD_PAD" > $TOUCHPAD
  echo "$OLD_WAKE" > $PARAM
}

test_suspend() {
  echo; echo "== Normal suspend"
  echo; echo ">>> Suspend in 4 s. Do not touch anything, the laptop wakes up by itself after 10 s."
  do_suspend 10
  echo "      slept $SLEPT s, woken by '${WAKER:-unknown}'"
  [ "$SLEPT" -gt 0 ] || fail "the laptop did not suspend"
  expect_touch "after suspend"
}

echo "Module version: $(cat /sys/module/$M/version)"
case "$MODE" in coldstart|wake|suspend|all) echo "Save your work first: a crash is unlikely, but possible." ;; esac
case "$MODE" in
  all) test_touch; test_coldstart; test_wake; test_suspend ;;
  *) "test_$MODE" ;;
esac
echo; echo "RESULT: $FAILS failed"
[ "$FAILS" = 0 ]

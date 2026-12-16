#!/bin/bash
# Recover the CyberPower UPS when its USB interface hangs: it stays enumerated
# but stops answering, and restarting the NUT driver does not help.
#
# Runs every minute from nut-usb-watchdog.timer. After FAIL_LIMIT bad reads it
# stops the driver, resets only the UPS's USB device, and starts the driver
# again once a one-shot read shows the UPS answers. That includes a UPS on
# battery: if the battery is low, NUT then shuts down this host and the NAS,
# which beats losing power without a clean shutdown.
set -u

UPS="${UPS:-nutdev1}"
USB_ID="${USB_ID:-0764:0601}"
UNIT="nut-driver@${UPS}.service"
DRIVER_BIN="${DRIVER_BIN:-/usr/lib/nut/usbhid-ups}"
STATE_DIR="${STATE_DIR:-/run/nut-usb-watchdog}"
FAIL_LIMIT="${FAIL_LIMIT:-3}"
RESET_COOLDOWN="${RESET_COOLDOWN:-600}"
NOW="${NOW:-$(date +%s)}"

fail_file="$STATE_DIR/failures"
held_file="$STATE_DIR/held" # exists while we hold the driver; epoch of last reset

log() { echo "nut-usb-watchdog: $*"; }

usb_present() { lsusb -d "$USB_ID" >/dev/null 2>&1; }

# Read the UPS directly. Only valid while the driver service is stopped.
probe_status() {
  timeout --kill-after=5 30 "$DRIVER_BIN" -a "$UPS" -d 1 2>/dev/null | sed -n 's/^ups\.status: //p'
}

# Start the driver if the UPS answers, on line power or on battery. Returns 0
# when started, 1 when the start failed, 2 when the UPS did not answer.
start_if_answering() {
  local status
  status=$(probe_status)
  if [ -z "$status" ]; then
    log "UPS does not answer, driver stays stopped"
    return 2
  fi
  log "UPS answers with status '$status', starting $UNIT"
  systemctl start "$UNIT" || return 1
  rm -f "$held_file" "$fail_file"
}

reset_ups() {
  if ! usb_present; then
    log "UPS $USB_ID is not on the USB bus, nothing to reset"
    return 1
  fi
  # Mark the hold before stopping, so an interrupted run is picked up next time.
  echo "$NOW" > "$held_file" || return 1
  [ "$unit_state" = inactive ] || systemctl stop "$UNIT" || return 1
  log "resetting USB device $USB_ID"
  usbreset "$USB_ID" || log "usbreset failed"
  sleep 5
  start_if_answering
}

mkdir -p "$STATE_DIR" || exit 1
unit_state=$(systemctl show -p ActiveState --value "$UNIT")

if [ -e "$held_file" ]; then
  if [ "$unit_state" = inactive ] || [ "$unit_state" = failed ]; then
    start_if_answering
    result=$?
    [ "$result" -eq 2 ] || exit "$result"
    last_reset=$(cat "$held_file")
    [ $((NOW - ${last_reset:-0})) -ge "$RESET_COOLDOWN" ] || exit 1
    reset_ups
    exit
  fi
  rm -f "$held_file" # someone else started the driver
fi

# upsc prints the status on stdout, or "Error: ..." on stderr.
if reply=$(upsc "$UPS@localhost" ups.status 2>&1); then
  rm -f "$fail_file"
  exit 0
fi

case "$reply" in
  *"Data stale"* | *"Driver not connected"*) ;;
  *)
    log "not a USB hang, ignoring: $reply"
    exit 0
    ;;
esac

if [ "$unit_state" = inactive ]; then
  log "$UNIT was stopped on purpose, ignoring"
  exit 0
fi

failures=$(($(cat "$fail_file" 2>/dev/null || echo 0) + 1))
echo "$failures" > "$fail_file"
log "UPS unreadable ($failures of $FAIL_LIMIT)"
[ "$failures" -ge "$FAIL_LIMIT" ] || exit 0
reset_ups

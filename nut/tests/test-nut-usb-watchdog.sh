#!/bin/bash
# Tests for nut-usb-watchdog.sh. Every external command that touches NUT, USB
# or systemd is replaced by a stub, so this never reaches a real UPS.
set -u

here=$(cd "$(dirname "$0")" && pwd)
script="$here/../nut-usb-watchdog.sh"
failures=0

setup() {
  work=$(mktemp -d)
  mkdir "$work/bin" "$work/state"
  calls="$work/calls"
  : > "$calls"
  echo active > "$work/unit"
  echo present > "$work/usb"
  echo "OL" > "$work/probe"          # what a one-shot driver read returns
  echo "OL" > "$work/probe_after"    # ... and once the USB reset has run
  echo "ok OL" > "$work/upsc"        # "ok <status>" or "err <message>"

  cat > "$work/bin/upsc" <<'STUB'
#!/bin/bash
read -r kind rest < "$WORK/upsc"
if [ "$kind" = ok ]; then echo "$rest"; else echo "Error: $rest" >&2; exit 1; fi
STUB
  cat > "$work/bin/systemctl" <<'STUB'
#!/bin/bash
case "$1" in
  show) cat "$WORK/unit" ;;
  stop) echo stop >> "$WORK/calls"; echo inactive > "$WORK/unit" ;;
  start) echo start >> "$WORK/calls"; echo active > "$WORK/unit" ;;
  *) echo "unexpected systemctl $*" >> "$WORK/calls"; exit 1 ;;
esac
STUB
  cat > "$work/bin/usbreset" <<'STUB'
#!/bin/bash
echo "usbreset $1" >> "$WORK/calls"
cp "$WORK/probe_after" "$WORK/probe"
STUB
  cat > "$work/bin/lsusb" <<'STUB'
#!/bin/bash
[ "$(cat "$WORK/usb")" = present ]
STUB
  cat > "$work/bin/timeout" <<'STUB'
#!/bin/bash
while [ "${1#-}" != "$1" ]; do shift; done
shift
exec "$@"
STUB
  cat > "$work/bin/fake-driver" <<'STUB'
#!/bin/bash
status=$(cat "$WORK/probe")
[ -n "$status" ] || { echo "No matching HID UPS found" >&2; exit 1; }
echo "battery.charge: 100"
echo "ups.status: $status"
STUB
  printf '#!/bin/bash\n' > "$work/bin/sleep"
  chmod +x "$work"/bin/*
}

run() { # run the watchdog N times (default 1)
  local i
  for ((i = 0; i < ${1:-1}; i++)); do
    WORK="$work" PATH="$work/bin:/usr/bin:/bin" STATE_DIR="$work/state" \
      DRIVER_BIN="$work/bin/fake-driver" NOW="${now:-1000}" \
      /bin/bash "$script" >> "$work/log" 2>&1
    rc=$?
  done
}

expect_calls() { # name, expected calls joined by commas
  local got
  got=$(paste -sd, "$calls")
  if [ "$got" = "$2" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected [$2], got [$got]"
    sed 's/^/       /' "$work/log"
    failures=$((failures + 1))
  fi
  rm -rf "$work"
}

recover="stop,usbreset 0764:0601,start"

setup; run 5
[ "$rc" -eq 0 ] || echo "exit status was $rc" >> "$calls"
expect_calls "healthy UPS is left alone" ""

setup; echo "ok OB DISCHRG" > "$work/upsc"; run 5
expect_calls "readable UPS on battery is left alone" ""

setup; echo "err Data stale" > "$work/upsc"; run 2
expect_calls "two stale reads are tolerated" ""

setup; echo "err Data stale" > "$work/upsc"; run 3
expect_calls "third stale read resets the UPS and starts the driver" "$recover"

setup; echo "err Driver not connected" > "$work/upsc"; echo activating > "$work/unit"; run 3
expect_calls "driver stuck in its restart loop counts as a hang" "$recover"

setup; echo "err Data stale" > "$work/upsc"; run 2
echo "ok OL" > "$work/upsc"; run 1; echo "err Data stale" > "$work/upsc"; run 2
expect_calls "a good read clears the failure count" ""

setup; echo "err Connection failure: Connection refused" > "$work/upsc"; run 5
expect_calls "upsd being down is not a USB hang" ""

setup; echo "err Driver not connected" > "$work/upsc"; echo inactive > "$work/unit"; run 5
expect_calls "a driver stopped by the admin stays stopped" ""

setup; echo "err Data stale" > "$work/upsc"; echo absent > "$work/usb"; run 5
expect_calls "an unplugged UPS is not reset" ""

setup; echo "err Data stale" > "$work/upsc"; echo "OB DISCHRG LB" > "$work/probe_after"; run 3
expect_calls "driver starts when the UPS comes back on battery" "$recover"

setup; echo "err Data stale" > "$work/upsc"; : > "$work/probe_after"; run 3
echo "err Driver not connected" > "$work/upsc"; echo "OB DISCHRG" > "$work/probe"; run 1
expect_calls "held driver starts as soon as the UPS answers" "$recover"

setup; echo "err Data stale" > "$work/upsc"; : > "$work/probe_after"; run 8
expect_calls "a failed reset is not repeated within the cooldown" "stop,usbreset 0764:0601"

setup; echo "err Data stale" > "$work/upsc"; : > "$work/probe_after"; run 3
echo OL > "$work/probe_after"; now=1600; run 1; unset now
expect_calls "a failed reset is retried after the cooldown" "stop,usbreset 0764:0601,usbreset 0764:0601,start"

setup; echo "err Data stale" > "$work/upsc"; : > "$work/probe_after"; run 3
[ "$rc" -ne 0 ] || echo "exit status was 0" >> "$calls"
expect_calls "failed recovery exits non-zero" "stop,usbreset 0764:0601"

if [ "$failures" -eq 0 ]; then
  echo "all passed"
else
  echo "$failures failed"
  exit 1
fi

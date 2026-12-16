# NUT USB watchdog

Runs on the Proxmox host `pve-ec200a`, which has the CyberPower OR1500LCDRT2U on USB and
serves it to TrueNAS through NUT.

The UPS's USB interface sometimes hangs: `lsusb` still lists it, but it stops answering.
NUT then logs `insufficient permissions on everything` (misleading) and clients see
`Data stale`. Restarting the driver does not help; resetting the USB device does.

Every minute the watchdog reads the UPS from `upsd`. After 3 failed reads in a row it:

1. stops `nut-driver@nutdev1`
2. resets only USB device `0764:0601`
3. reads the UPS directly, and starts the driver if the UPS answers

If the UPS does not answer, it tries another reset after 10 minutes. The driver also starts when
the UPS is on battery, so an outage during a hang still ends in a clean shutdown. The cost: **if
the UPS wrongly reports on battery with low charge right after a reset, the Proxmox host and
TrueNAS shut down**.

It leaves the driver alone when `upsd` is down, when the UPS is unplugged from USB, or when
someone stopped the driver by hand.

## Install

```bash
scp nut/nut-usb-watchdog.{sh,service,timer} root@192.168.253.110:/root/
ssh root@192.168.253.110 'cd /root &&
  install -m 0755 nut-usb-watchdog.sh /usr/local/sbin/ &&
  install -m 0644 nut-usb-watchdog.service nut-usb-watchdog.timer /etc/systemd/system/ &&
  rm nut-usb-watchdog.sh nut-usb-watchdog.service nut-usb-watchdog.timer &&
  systemctl daemon-reload && systemctl enable --now nut-usb-watchdog.timer'
```

Logs: `journalctl -u nut-usb-watchdog`. Pause it: `systemctl stop nut-usb-watchdog.timer`.

## Test

```bash
bash nut/tests/test-nut-usb-watchdog.sh
```

All NUT, USB and systemd commands are stubbed, so this is safe to run anywhere.

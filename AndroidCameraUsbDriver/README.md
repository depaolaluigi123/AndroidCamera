# AndroidCameraUsbDriver

Userspace driver that turns a phone in **USB Device** mode into a Linux V4L2 webcam.

```
Phone (ACUS binary TCP on 127.0.0.1:PORT)
        │  adb forward tcp:<host port picked by adb> tcp:PORT
        ▼
acus_driver  ──write──►  /dev/videoN (v4l2loopback)
        │
        ▼
OBS → Video Capture Device (V4L2)
```

No HTTP is used. Frames travel as the binary **ACUS** protocol over USB debugging
(`adb forward` maps a host port to the phone server). The host port is picked by adb
(`adb forward tcp:0 tcp:PORT`) and is private to each driver instance, so several phones on the
same device port never steal each other's host port; the forward is removed on exit.

## Build

```bash
make
# → bin/acus_driver
```

## Probe / stream

```bash
# Handshake only (JSON on stdout)
./bin/acus_driver --probe --serial DEVICE_SERIAL --port 2743

# Feed a loopback node
./bin/acus_driver --serial DEVICE_SERIAL --port 2743 --device /dev/video2
```

Useful options: `--adb PATH` (adb binary to use; the GUI passes its own), `--no-forward` with
`--host HOST` to connect to an ACUS server that is already reachable. The default port is 2743.

Normally you do not run this by hand: `AndroidCameraLinuxGui` starts it when you click **Enable webcam** for a phone discovered in USB Device mode.

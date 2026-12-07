# AndroidCamera Linux GUI

Linux GUI to connect **AndroidCamera Webcam** phones to OBS.

It sits next to the Android project:

```
GitHub Projects/
├── AndroidCamera/           # Android app
└── AndroidCameraLinuxGui/   # this GUI
```

## What it does

1. Lists the phones with an **active webcam service**: over USB (ADB: USB Device, USB Tethering, `adb forward`) and over Wi‑Fi (scan of `192.168.1.0/24` on port 2743, or **Add IP source**)
2. Shows the **name** set in the app, endpoint, resolution, FPS and format (YUV / JPEG)
3. **Enable webcam** publishes the phone as a V4L2 webcam `/dev/videoN`:
   - **USB Tethering / IP**: `curl` + `ffmpeg` from the HTTP stream (YUV or MJPEG)
   - **USB Device**: `AndroidCameraUsbDriver` driver (`acus_driver`) via `adb forward` (no HTTP)
4. **Disable webcam** stops the bridge for that phone (no password / no `modprobe`)
5. A watchdog disables phones that stop streaming on their own (after 5 s)
6. In OBS: **Sources → Video Capture Device (V4L2)** → select the `/dev/videoN` shown in the **OBS** column

## Requirements

- Python 3.10+ with `tkinter` (`python3-tk`) and `python3-venv`; **Pillow** is installed by `run.sh` into the `.venv` venv
- `adb`: the GUI uses its own copy in `android_camera_gui/bin/adb` (downloaded from the official platform-tools when missing)
- `v4l2loopback-dkms`, `v4l-utils` (`v4l2-ctl`), `ffmpeg`, `curl`, `psmisc` (`fuser`)
- `build-essential` to build `acus_driver` (done by `run.sh`)
- Root permissions only at startup, when `run.sh` has to load `v4l2loopback` (`sudo`); at runtime the GUI never runs `modprobe`

## Launch

From the monorepo root (also loads `.env`):

```bash
./run-linux-gui.sh
```

or from the subdirectory:

```bash
cd AndroidCameraLinuxGui
./run.sh
```

or:

```bash
python3 -m android_camera_gui
```

## Usage

1. On the phone: open AndroidCamera Webcam, set a unique name, choose the mode
   (**USB Tethering**, **USB Device** or **IP**) and start the service
2. Connect the phone in USB debug mode and authorize the PC  
   (for **USB Device** neither tethering nor Wi‑Fi is required)
3. In the GUI press **Refresh**, select the phone, **Enable webcam**
4. In OBS select the `/dev/videoN` shown in the **OBS** column (source **Video Capture Device (V4L2)**)

**Live preview:** with a phone selected, the **In-app preview** button opens a preview window directly inside the GUI (Pillow). When the phone is already enabled the preview reads from `/dev/videoN`, so the phone does not have to send a second stream.

You can enable multiple phones simultaneously (each with a different name). With v4l2loopback 0.12.x there are at most 8 slots.

After a stop/start of the service on the phone, or after a resolution/FPS/format change in the app, press **Enable webcam** again.

### Main buttons

| Button | What it does | Root password? |
| --- | --- | --- |
| **Refresh** | Searches the phones again (ADB + Wi‑Fi scan) | No |
| **Enable webcam** | Assigns/reuses a `/dev/videoN` slot and starts the bridge (`curl \| ffmpeg` or `acus_driver`) | No |
| **Disable Webcam** | Stops the bridge and removes the phone from the state (`devices.tsv`). If a consumer (e.g. OBS) still holds the node open, the slot stays reserved for that phone | No |
| **Enable all** | Enables every phone in the list (one endpoint per phone, USB preferred) | No |
| **Disable all** | Stops every active bridge | No |
| **Add IP source** | Manually adds a phone reachable over the network (`IP:port`) | No |
| **In-app preview** | Opens the live preview window (enabling the phone first if needed) | No |

### What the **Enable webcam** button does

1. **Re-checks the phone right now** (USB Device/ACUS or HTTP): the list may be stale after a mode switch in the app.
2. **Reads the real stream format** (`/stream.info` or ACUS handshake): resolution, FPS, YUV/JPEG, quality.
3. **Same phone already active with the same format** → nothing is touched.
4. **Picks the slot**: reuses the phone's `/dev/videoN` when the format is the same; if the format changed and the old node is still open by a consumer (e.g. OBS), that node is left alone and a new slot is used; otherwise it takes the first free v4l2loopback slot. Real webcams are never used.
5. **Sets the format** on the loopback (`v4l2-ctl`, `keep_format`/`sustain_framerate`) and starts the bridge; if the slot does not work it tries the next free one.
6. **Verifies** that the loopback reports the expected resolution and that `/dev/videoN` produces frames (or that the bridge is running and the device is already in use by a consumer).

The slots are created by `run.sh` at startup: the button never runs `modprobe` and never asks for a password.

## Language

**IT** / **EN** buttons at the top right. Strings are in separate modules:

- `android_camera_gui/i18n/it.py`
- `android_camera_gui/i18n/en.py`
- contract: `android_camera_gui/i18n/strings_base.py`

The choice is saved in `~/.config/androidcamera-gui/config.json`.
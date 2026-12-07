# AndroidCamera (Linux GUI, Python version)

**AndroidCamera** lets you use one or more Android phones' cameras as a V4L2 webcam on Linux (for example in OBS). This folder contains the Linux GUI, to run from source with Python, and the USB driver it builds.

The phone app (APK) is not in this archive: download it from the [Releases page](https://github.com/depaolaluigi123/AndroidCamera/releases), a single universal APK that installs on any phone. The full documentation is at https://github.com/depaolaluigi123/AndroidCamera .

Italian version: [README-IT.md](README-IT.md)

## Contents of the folder

- `AndroidCameraLinuxGui/`: the GUI (`android_camera_gui/`, `requirements.txt`, `run.sh`)
- `AndroidCameraUsbDriver/`: sources of `acus_driver` (USB Device mode), built by `run.sh`
- `run-linux-gui.sh`: loads `.env` and starts the GUI
- `install-deps.sh`: installs the system packages (Debian / Ubuntu)
- `.env`: settings

## Requirements

Debian / Ubuntu and derivatives. The needed packages (`v4l2loopback-dkms`, `v4l-utils`, `ffmpeg`, `curl`, `python3-tk`, `python3-venv`, `build-essential`, `psmisc`, `adb`, kernel headers) are installed with:

```bash
./install-deps.sh
```

The GUI needs Python 3.10 or newer. `run.sh` creates the virtual environment (`AndroidCameraLinuxGui/.venv`) and installs Pillow in it.

## Start the program

```bash
./run-linux-gui.sh
```

It loads `.env`, loads `v4l2loopback` with the requested number of slots (it asks for the sudo password once if needed) and opens the GUI. Then, on the phone, start the webcam service in the app and, in the GUI, press **Refresh** and **Enable webcam**. In OBS add a **Video Capture Device (V4L2)** source and select the `/dev/videoN` shown in the **OBS** column.

If the scripts are not executable after extracting (`Permission denied`), run `chmod +x run-linux-gui.sh install-deps.sh AndroidCameraLinuxGui/run.sh`.

## Settings (`.env`)

| Variable | Meaning |
| --- | --- |
| `ACUS_MAX_RETRIES` | Reconnections in USB Device mode after an error, then stop |
| `V4L2_SLOTS` | Number of `/dev/videoN` slots created at startup (v4l2loopback 0.12.x creates at most 8) |
| `SUBNET_SCAN_MAX_CONCURRENT` | Concurrent requests when scanning `192.168.1.0/24` |

After changing `V4L2_SLOTS`, close OBS/VLC and launch `./run-linux-gui.sh` again.

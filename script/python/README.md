<details open>
<summary><b>EN English</b></summary>

# AndroidCamera (Linux GUI, Python version)

**AndroidCamera** lets you use one or more Android phones' cameras as a V4L2 webcam on Linux (for example in OBS). This folder contains the Linux GUI, to run from source with Python, and the USB driver it builds.

The phone app (APK) is not in this archive: download it from the [Releases page](https://github.com/depaolaluigi123/AndroidCamera/releases), a single universal APK that installs on any phone. The full documentation is at https://github.com/depaolaluigi123/AndroidCamera .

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

</details>

<details>
<summary><b>IT Italiano</b></summary>

# AndroidCamera (GUI Linux, versione Python)

**AndroidCamera** permette di usare le fotocamere di uno o più telefoni Android come webcam V4L2 su Linux (ad esempio in OBS). Questa cartella contiene la GUI per Linux, da avviare dal codice sorgente con Python, e il driver USB che essa compila.

L'app per il telefono (APK) non è in questo archivio: scaricala dalla [pagina delle Release](https://github.com/depaolaluigi123/AndroidCamera/releases), un unico APK universale che si installa su qualsiasi telefono. La documentazione completa è su https://github.com/depaolaluigi123/AndroidCamera .

## Contenuto della cartella

- `AndroidCameraLinuxGui/`: la GUI (`android_camera_gui/`, `requirements.txt`, `run.sh`)
- `AndroidCameraUsbDriver/`: sorgenti di `acus_driver` (modalità USB Device), compilato da `run.sh`
- `run-linux-gui.sh`: carica `.env` e avvia la GUI
- `install-deps.sh`: installa i pacchetti di sistema (Debian / Ubuntu)
- `.env`: impostazioni

## Requisiti

Debian / Ubuntu e derivate. I pacchetti necessari (`v4l2loopback-dkms`, `v4l-utils`, `ffmpeg`, `curl`, `python3-tk`, `python3-venv`, `build-essential`, `psmisc`, `adb`, header del kernel) si installano con:

```bash
./install-deps.sh
```

La GUI richiede Python 3.10 o successivo. `run.sh` crea l'ambiente virtuale (`AndroidCameraLinuxGui/.venv`) e vi installa Pillow.

## Avviare il programma

```bash
./run-linux-gui.sh
```

Carica `.env`, carica `v4l2loopback` con il numero di slot richiesto (chiede una volta la password sudo, se serve) e apre la GUI. Poi, sul telefono, avvia il servizio webcam nell'app e, nella GUI, premi **Refresh** e **Enable webcam**. In OBS aggiungi una sorgente **Video Capture Device (V4L2)** e seleziona il `/dev/videoN` mostrato nella colonna **OBS**.

Se gli script non sono eseguibili dopo l'estrazione (`Permission denied`), esegui `chmod +x run-linux-gui.sh install-deps.sh AndroidCameraLinuxGui/run.sh`.

## Impostazioni (`.env`)

| Variabile | Significato |
| --- | --- |
| `ACUS_MAX_RETRIES` | Riconnessioni in modalità USB Device dopo un errore, poi si ferma |
| `V4L2_SLOTS` | Numero di slot `/dev/videoN` creati all'avvio (v4l2loopback 0.12.x ne crea al massimo 8) |
| `SUBNET_SCAN_MAX_CONCURRENT` | Richieste simultanee nella scansione di `192.168.1.0/24` |

Dopo aver cambiato `V4L2_SLOTS`, chiudi OBS/VLC e rilancia `./run-linux-gui.sh`.

</details>

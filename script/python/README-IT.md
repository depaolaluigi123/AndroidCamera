# AndroidCamera (GUI Linux, versione Python)

**AndroidCamera** permette di usare le fotocamere di uno o più telefoni Android come webcam V4L2 su Linux (ad esempio in OBS). Questa cartella contiene la GUI per Linux, da avviare dal codice sorgente con Python, e il driver USB che essa compila.

L'app per il telefono (APK) non è in questo archivio: scaricala dalla [pagina delle Release](https://github.com/depaolaluigi123/AndroidCamera/releases), un unico APK universale che si installa su qualsiasi telefono. La documentazione completa è su https://github.com/depaolaluigi123/AndroidCamera .

Versione inglese: [README.md](README.md)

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

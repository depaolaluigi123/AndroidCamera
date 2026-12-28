<details open>
<summary><b>EN English</b></summary>

<p align="center">
  <img src="readme-images/icon.png" width="128" height="128" alt="AndroidCamera icon">
</p>

<h1 align="center">AndroidCamera</h1>

<p align="center">
  Project to use one or more Android phones' cameras as a V4L2 webcam on Linux (OBS).
</p>

```
AndroidCamera/                 ← this folder (parent repo)
├── AndroidCamera/             # Android app
├── AndroidCameraLinuxGui/     # Python GUI to enable phones for OBS
├── AndroidCameraUsbDriver/    # userspace USB Device driver (ACUS → V4L2)
├── .env                       # ACUS_MAX_RETRIES, V4L2_SLOTS, SUBNET_SCAN_MAX_CONCURRENT
├── run-linux-gui.sh
└── README.md                  # this file
```

### Connection modes (Android app)

| Mode | Transport | Notes |
| --- | --- | --- |
| **USB Tethering** | HTTP (YUV or JPEG) over RNDIS IP | Requires active USB tethering |
| **USB Device** | Binary ACUS protocol via `adb forward` | USB debug only; the `acus_driver` writes to `/dev/videoN` |
| **IP (LAN)** | HTTP (YUV or JPEG) over Wi‑Fi | Same network as the PC |

- App: see [AndroidCamera/README.md](AndroidCamera/README.md)
- GUI: `./run-linux-gui.sh` (or see [AndroidCameraLinuxGui/README.md](AndroidCameraLinuxGui/README.md))

## Screenshots

<div align="center">

<table align="center">
<tr>
<td align="center"><a href="readme-images/main.png"><img src="readme-images/main.png" width="320" alt="Main screen"></a></td>
<td align="center"><a href="readme-images/controls-and-modes.png"><img src="readme-images/controls-and-modes.png" width="320" alt="Controls and connection modes"></a></td>
</tr>
<tr>
<td align="center">Camera selection and live preview</td>
<td align="center">Flash, fullscreen, manual focus/ISO, rotate 180° and connection modes</td>
</tr>
<tr>
<td align="center"><a href="readme-images/stream-settings.png"><img src="readme-images/stream-settings.png" width="320" alt="Stream settings"></a></td>
<td align="center"><a href="readme-images/service-running.png"><img src="readme-images/service-running.png" width="320" alt="Service running"></a></td>
</tr>
<tr>
<td align="center">Resolution, FPS, orientation, stream format, JPEG quality and name</td>
<td align="center">Active webcam service with OBS setup</td>
</tr>
<tr>
<td colspan="2" align="center"><a href="readme-images/gui-wifi-enabled.png"><img src="readme-images/gui-wifi-enabled.png" width="640" alt="Linux GUI with Wi-Fi camera enabled"></a></td>
</tr>
<tr>
<td colspan="2" align="center">Linux GUI: phone connected over Wi‑Fi and webcam enabled</td>
</tr>
<tr>
<td colspan="2" align="center"><a href="readme-images/gui-preview.png"><img src="readme-images/gui-preview.png" width="640" alt="Linux GUI with in-app camera preview"></a></td>
</tr>
<tr>
<td colspan="2" align="center">Linux GUI with in-app preview of the active camera</td>
</tr>
</table>

</div>

## System packages required (Linux PC)

The following system components are needed (Debian/Ubuntu and derivatives):

| Package | Purpose |
| --- | --- |
| `v4l2loopback-dkms` | Kernel module that creates virtual webcam nodes `/dev/videoN` |
| `v4l2loopback-utils` | Optional utilities (`v4l2loopback-ctl`, etc.) |
| `v4l-utils` | `v4l2-ctl`: the GUI uses it to recognise and configure every `/dev/videoN` (**required**) |
| `ffmpeg` | Bridge from the phone's HTTP stream (YUV/JPEG) to the V4L2 device |
| `curl` | Downloads the HTTP stream from the phone and pipes it to `ffmpeg` |
| `adb` / platform-tools | Discovers phones in USB debug mode (the GUI uses its own `adb` in `AndroidCameraLinuxGui/android_camera_gui/bin/`, downloaded from the official platform-tools when missing) |
| `python3` + `python3-tk` + `python3-venv` | GUI in `AndroidCameraLinuxGui` (`run.sh` creates a venv) |
| `build-essential` | `gcc`/`make` to build `acus_driver` |
| `psmisc` | `fuser`: who holds a `/dev/videoN` open |
| kernel headers for DKMS | Compile `v4l2loopback` (usually `linux-headers-$(uname -r)`) |

### Installation script

From the parent directory:

```bash
./install-deps.sh              # base packages (+ adb from apt)
```

Alternatively, manually:

```bash
sudo apt update
sudo apt install -y \
  v4l2loopback-dkms v4l2loopback-utils v4l-utils \
  ffmpeg curl \
  python3 python3-tk python3-venv \
  adb build-essential psmisc \
  linux-headers-$(uname -r)
```

The GUI always uses the same `adb` (the one in `AndroidCameraLinuxGui/android_camera_gui/bin/`) and passes it to `acus_driver` too: two adb clients of different versions would keep restarting each other's adb server.

OBS Studio is optional but the typical target (`obs-studio` + source **Video Capture Device (V4L2)**).

The Python GUI requires **Pillow** (in-app preview): `run.sh` installs it automatically in a venv (`AndroidCameraLinuxGui/.venv`). There is no OBS WebSocket integration anymore.

## Kernel module `v4l2loopback`

**Not** loaded automatically at every PC boot. The `v4l2loopback-dkms` package installs/compiles it; loading is handled by `run.sh` (see below) at **every GUI startup**, not by a systemd service.

At **computer reboot** the module is unloaded along with the rest of the kernel: the `/dev/videoN` created in the previous session disappear, and also `/tmp/androidcamera-v4l2/` (state + bridge PIDs) is cleared. There is no daemon that automatically "restarts" the Android webcams: after boot just re-launch the GUI (`./run-linux-gui.sh`).

### Loading the slots from `run.sh`

`run-linux-gui.sh` (which calls `AndroidCameraLinuxGui/run.sh`) loads `v4l2loopback` with at least `V4L2_SLOTS` slots (read from the `.env` file) **before** starting the Python GUI:

- if the module already has ≥ N of **our** slots (v4l2loopback nodes in `/sys/class/video4linux`, recognised by their `max_openers` attribute; real webcams don't count) → does nothing (immediate startup, no password);
- if not loaded → `modprobe v4l2loopback devices=N`;
- if it has fewer than N → unload and reload with N slots;
- if unloading fails (OBS/VLC holds a `/dev/videoN` open) → **blocks** the GUI with a clear error.

`run.sh` uses **auto-assignment** (no `video_nr`/`card_label`):

```bash
sudo modprobe v4l2loopback devices=N exclusive_caps=0 max_buffers=8
```

Important parameters:

- `devices` – how many virtual nodes to create (=`V4L2_SLOTS`); the `/dev/videoN` indices are chosen by the kernel among free minors
- `exclusive_caps=0`, `max_buffers=8` – settings tested with the ACUS driver and the GUI

**Why we don't pin `video_nr`/`card_label`.** On the dkms in use the `video_nr` array has **fixed size (8 entries)**: passing a list of N>8 elements fails `modprobe` with `EINVAL`. With auto-assignment we don't control which `/dev/videoN` get assigned (may include `/dev/video0`): this is not a problem, because the GUI picks the slots by reading `/sys/class/video4linux`.

**8-slot limit of v4l2loopback 0.12.x (Debian 12).** The module creates at most `MAX_DEVICES` = 8 devices per load: `devices=10` is accepted but silently reduced to 8 (`dmesg`: *"number of devices is limited to: 8"*). `run.sh` reads the limit from the module (length of `parameters/video_nr`) and reduces `V4L2_SLOTS` accordingly, with a warning. More than 8 slots require a v4l2loopback build with a larger `MAX_DEVICES`.

To get the required root privileges for `modprobe`, `run.sh` requests the sudo ticket in advance (`sudo -v`): if no valid ticket exists, it asks for the password **once** at the beginning, then reuses the ticket for subsequent `modprobe` calls. Alternatively, you can launch `sudo ./run-linux-gui.sh`.

### How to start usually

1. Connect the phone to the PC with a USB cable and **manually enable USB Tethering** on the phone  
   (Settings → Network / Connections → Hotspot & tethering → **USB Tethering**).  
   This is required for cable use (as an alternative to Wi‑Fi / IP LAN mode).
2. In the Android app start the webcam service in **USB Tethering** mode.
3. On the PC: `./run-linux-gui.sh` (loads the V4L2 slots, then opens the GUI).  
   In the GUI click **Enable webcam** to host the phone as a `/dev/videoN`.  
   Full button sequence:  
   [AndroidCameraLinuxGui/README.md — What the "Enable webcam" button does](AndroidCameraLinuxGui/README.md#what-the-enable-webcam-button-does).

**Disable** stops only the bridge and updates the state: it does not unload/reload the module — see [AndroidCameraLinuxGui/README.md — Main buttons](AndroidCameraLinuxGui/README.md#main-buttons).

Verify the module is loaded:

```bash
lsmod | grep v4l2loopback
v4l2-ctl --list-devices   # package v4l-utils
ls /sys/class/video4linux/*/max_openers   # one line per v4l2loopback slot
```

Unload the module (only if no program is using it, e.g. OBS closed):

```bash
sudo modprobe -r v4l2loopback
```

### Changing the number of slots

Edit `V4L2_SLOTS` in the `.env` file (integer >= 1, default 10; with v4l2loopback 0.12.x the effective maximum is 8, see above), then:

1. **close OBS/VLC** and any other programs using a webcam (otherwise `run.sh` cannot unload `v4l2loopback` to recreate the slots);
2. re-launch `./run-linux-gui.sh`.

No systemd service or computer reboot is needed: the slots are recreated at every GUI startup by `run.sh`.

> ⚠️ Do not manually create `/etc/modules-load.d/v4l2loopback.conf`: that file
> would cause a "naked" `v4l2loopback` load at boot with **default** parameters,
> which would then prevent `run.sh` from unloading the module to recreate the
> slots with the requested number.

## Runtime state on PC: `/tmp/androidcamera-v4l2/`

When you enable a phone (GUI **Enable webcam**), this temporary folder is used on the computer — **not** `/etc/`.

| Path | Role |
| --- | --- |
| `/tmp/androidcamera-v4l2/` | V4L2 bridge state folder |
| `/tmp/androidcamera-v4l2/devices.tsv` | List of enabled phones (name → `/dev/videoN`, stream URL, resolution, FPS, …) |
| `/tmp/androidcamera-v4l2/<name>.pid` | PID of the bridge process (`curl` \| `ffmpeg`, or `acus_driver`) |
| `/tmp/androidcamera-v4l2/<name>.log` | Bridge log |

The virtual webcams appear as kernel nodes:

- `/dev/videoN` (e.g. `/dev/video2`, `/dev/video7`)
- Name in OBS: with auto-assignment the nodes are called *Dummy video device (0x000N)* and the name cannot be changed at runtime: pick the source by the `/dev/videoN` shown in the GUI's **OBS** column

### Format of `devices.tsv`

One line per phone, fields separated by tabs:

```text
label  video_nr  port  stream_url  in_w  in_h  out_w  out_h  fps  rotation  loopback_pixfmt  key  consumer_attached  stream_format  jpeg_quality
```

Example:

```text
AndroidCamera1 1280x720	2	2743	acus://6293befb@127.0.0.1:2743	1280	720	1280	720	60	0	YU12	AndroidCamera1@2743	0	YUV	0
```

`key` (= name@port) identifies the phone; `consumer_attached=1` marks a slot still held open by a consumer (e.g. OBS) after the phone was disabled. Rows written by older versions (fewer columns) are read with default values.

### How `N` in `/dev/videoN` is chosen

1. If the same phone (same `key`) is already in `devices.tsv` with the same format (resolution, FPS, format, quality, transport) → reuse its `video_nr`  
2. Otherwise → the first free **v4l2loopback** slot (lowest index) that is not assigned to another enabled phone and accepts an output format (`v4l2-ctl --get-fmt-video-out`); real webcams are never used  
3. If the bridge cannot start on that slot, the GUI tries the next free one

The folder is under `/tmp`: it's cleared at PC reboot; in that case just re-enable the phones from the GUI.

</details>

<details>
<summary><b>IT Italiano</b></summary>

<p align="center">
  <img src="readme-images/icon.png" width="128" height="128" alt="Icona AndroidCamera">
</p>

<h1 align="center">AndroidCamera</h1>

<p align="center">
  Progetto per usare le telecamere di uno o più telefoni Android come webcam V4L2 su Linux (OBS).
</p>

```
AndroidCamera/                 ← questa cartella (repo genitore)
├── AndroidCamera/             # app Android
├── AndroidCameraLinuxGui/     # GUI Python per abilitare i telefoni in OBS
├── AndroidCameraUsbDriver/    # driver userspace USB Device (ACUS → V4L2)
├── .env                       # ACUS_MAX_RETRIES, V4L2_SLOTS, SUBNET_SCAN_MAX_CONCURRENT
├── run-linux-gui.sh
└── README.md                  # questo file
```

### Modalità di collegamento (app Android)

| Modalità | Trasporto | Note |
| --- | --- | --- |
| **USB Tethering** | HTTP (YUV o JPEG) su IP RNDIS | Serve tethering USB attivo |
| **USB Device** | Protocollo binario ACUS via `adb forward` | Solo debug USB; il driver `acus_driver` scrive su `/dev/videoN` |
| **IP (LAN)** | HTTP (YUV o JPEG) su Wi‑Fi | Stessa rete del PC |

- App: vedi [AndroidCamera/README.md](AndroidCamera/README.md)
- GUI: `./run-linux-gui.sh` (o vedi [AndroidCameraLinuxGui/README.md](AndroidCameraLinuxGui/README.md))

## Schermate

<div align="center">

<table align="center">
<tr>
<td align="center"><a href="readme-images/main.png"><img src="readme-images/main.png" width="320" alt="Schermata principale"></a></td>
<td align="center"><a href="readme-images/controls-and-modes.png"><img src="readme-images/controls-and-modes.png" width="320" alt="Controlli e modalità di collegamento"></a></td>
</tr>
<tr>
<td align="center">Scelta fotocamera e anteprima live</td>
<td align="center">Flash, schermo intero, fuoco manuale/ISO, rotazione 180° e modalità di collegamento</td>
</tr>
<tr>
<td align="center"><a href="readme-images/stream-settings.png"><img src="readme-images/stream-settings.png" width="320" alt="Impostazioni stream"></a></td>
<td align="center"><a href="readme-images/service-running.png"><img src="readme-images/service-running.png" width="320" alt="Servizio attivo"></a></td>
</tr>
<tr>
<td align="center">Risoluzione, FPS, orientamento, formato stream, qualità JPEG e nome</td>
<td align="center">Servizio webcam attivo con configurazione OBS</td>
</tr>
<tr>
<td colspan="2" align="center"><a href="readme-images/gui-wifi-enabled.png"><img src="readme-images/gui-wifi-enabled.png" width="640" alt="GUI Linux con telecamera Wi‑Fi abilitata"></a></td>
</tr>
<tr>
<td colspan="2" align="center">GUI Linux: telefono collegato via Wi‑Fi e webcam abilitata</td>
</tr>
<tr>
<td colspan="2" align="center"><a href="readme-images/gui-preview.png"><img src="readme-images/gui-preview.png" width="640" alt="GUI Linux con anteprima in-app della telecamera"></a></td>
</tr>
<tr>
<td colspan="2" align="center">GUI Linux con anteprima in-app della telecamera attiva</td>
</tr>
</table>

</div>

## Pacchetti necessari (PC Linux)

 Sul computer servono questi componenti di sistema (Debian/Ubuntu e derivate):

| Pacchetto | A cosa serve |
| --- | --- |
| `v4l2loopback-dkms` | Modulo kernel che crea le webcam virtuali `/dev/videoN` |
| `v4l2loopback-utils` | Utility opzionali (`v4l2loopback-ctl`, ecc.) |
| `v4l-utils` | `v4l2-ctl`: la GUI lo usa per riconoscere e configurare ogni `/dev/videoN` (**obbligatorio**) |
| `ffmpeg` | Bridge dallo stream HTTP (YUV/JPEG) del telefono verso il device V4L2 |
| `curl` | Scarica lo stream HTTP dal telefono e lo passa a `ffmpeg` |
| `adb` / platform-tools | Scopre i telefoni in USB debug (la GUI usa il proprio `adb` in `AndroidCameraLinuxGui/android_camera_gui/bin/`, scaricato dai platform-tools ufficiali se manca) |
| `python3` + `python3-tk` + `python3-venv` | GUI in `AndroidCameraLinuxGui` (`run.sh` crea una venv) |
| `build-essential` | `gcc`/`make` per compilare `acus_driver` |
| `psmisc` | `fuser`: chi tiene aperto un `/dev/videoN` |
| header/kernel per DKMS | Compilare `v4l2loopback` (di solito `linux-headers-$(uname -r)`) |

### Script di installazione

Dalla cartella genitore:

```bash
./install-deps.sh              # pacchetti base (+ adb da apt)
```

In alternativa, a mano:

```bash
sudo apt update
sudo apt install -y \
  v4l2loopback-dkms v4l2loopback-utils v4l-utils \
  ffmpeg curl \
  python3 python3-tk python3-venv \
  adb build-essential psmisc \
  linux-headers-$(uname -r)
```

La GUI usa sempre lo stesso `adb` (quello in `AndroidCameraLinuxGui/android_camera_gui/bin/`) e lo passa anche ad `acus_driver`: due client adb di versioni diverse si riavvierebbero a vicenda il server adb.

OBS Studio è opzionale ma è il target tipico (`obs-studio` + source **Video Capture Device (V4L2)**).

La GUI Python richiede **Pillow** (anteprima in-app): `run.sh` lo installa automaticamente in una venv (`AndroidCameraLinuxGui/.venv`). Non c'è più nessuna integrazione con OBS WebSocket.

## Modulo kernel `v4l2loopback`

**Non** viene caricato automaticamente a ogni avvio del PC. Il pacchetto `v4l2loopback-dkms` lo installa/compila; il caricamento avviene ad **ogni avvio della GUI** a cura di `run.sh` (vedi sotto), non da un service systemd.

Al **riavvio del computer** il modulo viene scaricato insieme al resto del kernel: i `/dev/videoN` creati in sessione precedente spariscono, e anche `/tmp/androidcamera-v4l2/` (state + PID bridge) viene svuotato. Non c'è un demone che "riaccende" da solo le webcam Android: dopo il boot basta rilanciare la GUI (`./run-linux-gui.sh`).

### Caricamento degli slot da `run.sh`

`run-linux-gui.sh` (che richiama `AndroidCameraLinuxGui/run.sh`) carica `v4l2loopback` con **almeno** `V4L2_SLOTS` slot (letto dal file `.env`) **prima** di far partire la GUI Python:

- se il modulo ha già ≥ N slot **nostri** (nodi v4l2loopback in `/sys/class/video4linux`, riconosciuti dall'attributo `max_openers`; le webcam reali non contano) → non fa nulla (avvio immediato, nessuna password);
- se non è caricato → `modprobe v4l2loopback devices=N`;
- se ne ha meno di N → lo scarica e lo ricarica con N slot;
- se lo scaricamento fallisce (OBS/VLC tengono aperto un `/dev/videoN`) → **blocca** la GUI con un errore chiaro.

`run.sh` usa **auto-assignment** (nessun `video_nr`/`card_label`):

```bash
sudo modprobe v4l2loopback devices=N exclusive_caps=0 max_buffers=8
```

Parametri importanti:

- `devices` – quanti nodi virtuali creare (=`V4L2_SLOTS`); gli indici `/dev/videoN` sono scelti dal kernel tra i minor liberi
- `exclusive_caps=0`, `max_buffers=8` – impostazioni testate col driver ACUS e la GUI

**Perché non pinniamo `video_nr`/`card_label`.** Sul dkms in uso l'array `video_nr` ha dimensione **fissa (8 entry)**: passare una lista di N>8 elementi fa fallire `modprobe` con `EINVAL`. Con auto-assignment non controlliamo quali `/dev/videoN` vengono assegnati (può essere incluso `/dev/video0`): non è un problema, perché la GUI sceglie gli slot leggendo `/sys/class/video4linux`.

**Limite di 8 slot di v4l2loopback 0.12.x (Debian 12).** Il modulo crea al massimo `MAX_DEVICES` = 8 dispositivi per caricamento: `devices=10` viene accettato ma ridotto in silenzio a 8 (`dmesg`: *"number of devices is limited to: 8"*). `run.sh` legge il limite dal modulo (lunghezza di `parameters/video_nr`) e riduce `V4L2_SLOTS` di conseguenza, con un avviso. Per avere più di 8 slot serve una versione di v4l2loopback compilata con un `MAX_DEVICES` maggiore.

Per ottenere i privilegi di root necessari a `modprobe`, `run.sh` richiede il ticket sudo in anticipo (`sudo -v`): se non esiste già un ticket valido, chiede la password **una sola volta** all'inizio, poi riusa il ticket per i `modprobe` successivi. In alternativa puoi lanciare `sudo ./run-linux-gui.sh`.

### Come si avvia di solito

1. Collega il telefono al PC con il cavo USB e **attiva manualmente USB Tethering** sul telefono  
   (Impostazioni → Rete / Connessioni → Hotspot e tethering → **USB Tethering** / Tethering USB).  
   Serve per la connessione via cavo (alternativa alla Wi‑Fi / modalità IP LAN).
2. Nell'app Android avvia il servizio webcam in modalità **USB Tethering**.
3. Sul PC: `./run-linux-gui.sh` (carica gli slot V4L2, poi apre la GUI).  
   Nella GUI premi **Abilita webcam** per hostare il telefono come `/dev/videoN`.  
   Sequenza completa del pulsante:  
   [AndroidCameraLinuxGui/README.md — Cosa fa il pulsante Abilita webcam](AndroidCameraLinuxGui/README.md#cosa-fa-il-pulsante-abilita-webcam).

**Disabilita** ferma solo il bridge e aggiorna lo state: non scarica/ricarica il modulo — vedi [AndroidCameraLinuxGui/README.md — Pulsanti principali](AndroidCameraLinuxGui/README.md#pulsanti-principali).

Verifica che il modulo sia caricato:

```bash
lsmod | grep v4l2loopback
v4l2-ctl --list-devices   # pacchetto v4l-utils
ls /sys/class/video4linux/*/max_openers   # una riga per ogni slot v4l2loopback
```

Scaricare il modulo (solo se nessun programma lo sta usando, es. OBS chiuso):

```bash
sudo modprobe -r v4l2loopback
```

### Modificare il numero di slot

Edita `V4L2_SLOTS` nel file `.env` (intero >= 1, default 10; con v4l2loopback 0.12.x il massimo effettivo è 8, vedi sopra), poi:

1. **chiudi OBS/VLC** e gli altri programmi che usano una webcam (altrimenti `run.sh` non può scaricare `v4l2loopback` per ricreare gli slot);
2. rilancia `./run-linux-gui.sh`.

Non serve né un service systemd né riavviare il computer: gli slot vengono
ricreati ad ogni avvio della GUI da `run.sh`.

> ⚠️ Non creare manualmente `/etc/modules-load.d/v4l2loopback.conf`: quel file
> causerebbe un caricamento "nudo" di `v4l2loopback` al boot con i parametri
> di **default**, che poi impedirebbe a `run.sh` di scaricare il modulo per
> ricreare gli slot col numero richiesto.

## Stato runtime sul PC: `/tmp/androidcamera-v4l2/`

Quando abiliti un telefono (GUI **Abilita webcam**), sul computer viene usata questa cartella temporanea — **non** `/etc/`.

| Percorso | Ruolo |
| --- | --- |
| `/tmp/androidcamera-v4l2/` | Cartella di stato del bridge V4L2 |
| `/tmp/androidcamera-v4l2/devices.tsv` | Elenco telefoni abilitati (nome → `/dev/videoN`, URL stream, risoluzione, FPS, …) |
| `/tmp/androidcamera-v4l2/<nome>.pid` | PID del processo bridge (`curl` \| `ffmpeg`, oppure `acus_driver`) |
| `/tmp/androidcamera-v4l2/<nome>.log` | Log del bridge |

Le webcam virtuali compaiono come nodi kernel:

- `/dev/videoN` (es. `/dev/video2`, `/dev/video7`)
- Nome in OBS: con l'auto-assignment i nodi si chiamano *Dummy video device (0x000N)* e il nome non è modificabile a runtime: scegli la sorgente in base al `/dev/videoN` mostrato nella colonna **OBS** della GUI

### Formato di `devices.tsv`

Una riga per telefono, campi separati da tab:

```text
label  video_nr  port  stream_url  in_w  in_h  out_w  out_h  fps  rotation  loopback_pixfmt  key  consumer_attached  stream_format  jpeg_quality
```

Esempio:

```text
AndroidCamera1 1280x720	2	2743	acus://6293befb@127.0.0.1:2743	1280	720	1280	720	60	0	YU12	AndroidCamera1@2743	0	YUV	0
```

`key` (= nome@porta) identifica il telefono; `consumer_attached=1` indica uno slot ancora aperto da un consumer (es. OBS) dopo la disabilitazione. Le righe scritte da versioni precedenti (con meno colonne) vengono lette con valori predefiniti.

### Come viene scelto `N` in `/dev/videoN`

1. Se lo stesso telefono (stessa `key`) è già in `devices.tsv` con lo stesso formato (risoluzione, FPS, formato, qualità, trasporto) → si riusa il suo `video_nr`  
2. Altrimenti → il primo slot **v4l2loopback** libero (indice più basso) che non sia assegnato a un altro telefono abilitato e che accetti un formato di output (`v4l2-ctl --get-fmt-video-out`); le webcam reali non vengono mai usate  
3. Se il bridge non parte su quello slot, la GUI prova lo slot libero successivo

La cartella è sotto `/tmp`: si svuota al riavvio del PC; in quel caso basta riabilitare i telefoni dalla GUI.

</details>

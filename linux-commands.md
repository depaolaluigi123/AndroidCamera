<details open>
<summary><b>EN English</b></summary>

# Linux commands used by AndroidCamera

## Managing v4l2loopback (virtual slots for USB Device webcam)

### Installing dependencies

`install-deps.sh` installs the system packages needed for AndroidCamera
(`v4l2loopback-dkms`, `v4l2loopback-utils`, `v4l-utils`, `ffmpeg`, `curl`,
`python3`, `python3-tk`, `python3-venv`, `adb`, `build-essential`, `psmisc`,
`linux-headers-$(uname -r)`).

**Example:**
```bash
sudo ./install-deps.sh
```

This script installs **only** the packages: it does NOT load v4l2loopback and does NOT
configure any automatic loading at OS boot. The module is loaded by `run.sh`
at GUI startup (see below).

### Loading slots at GUI startup

`run-linux-gui.sh` (which calls `AndroidCameraLinuxGui/run.sh`) loads the
`v4l2loopback` module with **at least** `V4L2_SLOTS` slots (read from the
`.env` file in the repo root) **before** starting the Python GUI.

Loading: `modprobe v4l2loopback devices=N exclusive_caps=0 max_buffers=8`
with `N = V4L2_SLOTS`. The `/dev/videoN` indices are chosen by the kernel
(auto-assignment): they are not pinned by `run.sh`, because on some dkms
the `video_nr` array has a fixed size (here 8) and passing a list longer
than 8 fails `modprobe` with `EINVAL`.

**Module limit:** `v4l2loopback` 0.12.x (Debian 12) creates at most
`MAX_DEVICES` = 8 devices per load and silently reduces `devices=N`
(`dmesg`: "number of devices is limited to: 8"). The limit equals the length
of the `/sys/module/v4l2loopback/parameters/video_nr` array: `run.sh` reads it
and reduces `V4L2_SLOTS` to that value with a warning (instead of reloading
the module at every launch).

Behavior of `run.sh`:

- if `v4l2loopback` is already loaded with at least `V4L2_SLOTS` of our slots →
  does nothing (no password prompt, immediate startup);
- if the module is not loaded → runs `modprobe v4l2loopback devices=N`;
- if the module is loaded with a number of slots **less** than N →
  unloads (`modprobe -r`) and reloads with N slots;
- if unloading fails (a consumer — typically OBS, VLC, or a browser —
  holds a `/dev/videoN` open) → **blocks** execution with an error,
  because without the needed slots the GUI cannot function.

The count of our slots counts the `/sys/class/video4linux/videoN` nodes that
expose the `max_openers` attribute, which only v4l2loopback devices have.
v4l2loopback nodes are *virtual* devices and have no `device/driver` symlink;
real webcams (`uvcvideo` & similar) have no `max_openers`, so they are never
included.

To get the root privileges needed for `modprobe`, `run.sh` requests the sudo
ticket in advance (`sudo -v`): if no valid sudo ticket exists, it asks for
the password once at the beginning, then reuses the ticket for subsequent
`modprobe` calls. Alternatively, you can run `sudo ./run-linux-gui.sh`.

**Example:**
```bash
./run-linux-gui.sh
# (or, to have privileges upfront:)
sudo ./run-linux-gui.sh
```

### Changing the number of slots

The number of `v4l2loopback` slots is defined in `.env` with the variable
`V4L2_SLOTS` (integer >= 1; default: 10). Values higher than the installed
module's limit (8 with v4l2loopback 0.12.x) are reduced to that limit by
`run.sh`. After changing the value:

1. close OBS/VLC and any other programs using a webcam
   (otherwise `run.sh` won't be able to unload `v4l2loopback`);
2. re-launch `./run-linux-gui.sh`.

It is not necessary to reboot the computer: the slots are recreated at every
GUI startup by `run.sh`.

### Support commands

```bash
# Check available video devices
ls -l /dev/video*

# List v4l2loopback devices
v4l2-ctl --list-devices

# Count ACTIVE v4l2loopback slots (v4l2loopback nodes are virtual: they are
# recognised by the max_openers attribute, which real webcams do not have)
for e in /sys/class/video4linux/video*; do
  [[ -e "$e/max_openers" ]] && echo "$e -> v4l2loopback"
done

# Most devices per load (= entries of the video_nr array)
cat /sys/module/v4l2loopback/parameters/video_nr
```

### Notes

- The `v4l2loopback` slots created by `run.sh` are "kernel-owned" and remain
  free until they are assigned to a phone.
- Multiple phones can be enabled simultaneously without unloading/
  reloading the module, because the GUI (never) unloads `v4l2loopback` at runtime.
- At **computer reboot** the module is unloaded together with the rest of
  the kernel, and the `/dev/videoN` created in the previous session disappear
  (along with the state in `/tmp/androidcamera-v4l2/`): no daemon restarts
  them on its own, just re-launch `./run-linux-gui.sh`.

</details>

<details>
<summary><b>IT Italiano</b></summary>

# Comandi Linux utilizzati da AndroidCamera

## Gestione v4l2loopback (slot virtuali per webcam USB Device)

### Installazione delle dipendenze

`install-deps.sh` installa i pacchetti di sistema necessari per AndroidCamera
(`v4l2loopback-dkms`, `v4l2loopback-utils`, `v4l-utils`, `ffmpeg`, `curl`,
`python3`, `python3-tk`, `python3-venv`, `adb`, `build-essential`, `psmisc`,
`linux-headers-$(uname -r)`).

**Esempio:**
```bash
sudo ./install-deps.sh
```

Questo script installa **solo** i pacchetti: NON carica v4l2loopback e NON
configura alcun caricamento automatico all'avvio del SO. Il modulo viene
caricato da `run.sh` all'avvio della GUI (vedi sotto).

### Caricamento degli slot all'avvio della GUI

`run-linux-gui.sh` (che richiama `AndroidCameraLinuxGui/run.sh`) carica il
modulo `v4l2loopback` con **almeno** `V4L2_SLOTS` slot (letto dal file
`.env` della repo root) **prima** di far partire la GUI Python.

Caricamento: `modprobe v4l2loopback devices=N exclusive_caps=0 max_buffers=8`
con `N = V4L2_SLOTS`. Gli indici `/dev/videoN` sono scelti dal kernel
(auto-assignment): non vengono pinnati da `run.sh`, perché su alcuni dkms
l'array `video_nr` ha dimensione fissa (qui 8) e passare una lista più
lunga di 8 fa fallire `modprobe` con `EINVAL`.

**Limite del modulo:** `v4l2loopback` 0.12.x (Debian 12) crea al massimo
`MAX_DEVICES` = 8 dispositivi per caricamento e riduce `devices=N` in silenzio
(`dmesg`: "number of devices is limited to: 8"). Il limite coincide con la
lunghezza dell'array `/sys/module/v4l2loopback/parameters/video_nr`: `run.sh`
lo legge e riduce `V4L2_SLOTS` a quel valore con un avviso (invece di
ricaricare il modulo a ogni avvio).

Comportamento di `run.sh`:

- se `v4l2loopback` è già caricato con almeno `V4L2_SLOTS` slot nostri →
  non fa nulla (nessuna richiesta di password, avvio immediato);
- se il modulo non è caricato → esegue `modprobe v4l2loopback devices=N`;
- se il modulo è caricato con un numero di slot **minore** di N → lo
  scarica (`modprobe -r`) e lo ricarica con N slot;
- se lo scaricamento fallisce (un consumer — tipicamente OBS, VLC o un
  browser — tiene aperto un `/dev/videoN`) → **blocca** l'esecuzione con un
  errore, perché senza gli slot necessari la GUI non può funzionare.

Il count degli slot nostri conta i nodi `/sys/class/video4linux/videoN` che
espongono l'attributo `max_openers`, presente solo nei dispositivi
v4l2loopback. I nodi v4l2loopback sono dispositivi *virtuali* e non hanno il
symlink `device/driver`; le webcam reali (`uvcvideo` & simili) non hanno
`max_openers` e quindi non vengono incluse.

Per ottenere i privilegi di root necessari a `modprobe`, `run.sh` richiede il
ticket sudo in anticipo (`sudo -v`): se non esiste già un ticket sudo valido,
chiede la password una volta sola all'inizio, poi riusa il ticket per i
`modprobe` successivi. In alternativa si può lanciare `sudo ./run-linux-gui.sh`.

**Esempio:**
```bash
./run-linux-gui.sh
# (oppure, per avere già i privilegi:)
sudo ./run-linux-gui.sh
```

### Modifica del numero di slot

Il numero di slot `v4l2loopback` è definito in `.env` con la variabile
`V4L2_SLOTS` (intero >= 1; default: 10). Valori più alti del limite del
modulo installato (8 con v4l2loopback 0.12.x) vengono ridotti a quel limite
da `run.sh`. Dopo aver modificato il valore:

1. chiudi OBS/VLC e gli altri programmi che usano una webcam
   (altrimenti `run.sh` non potrà scaricare `v4l2loopback`);
2. rilancia `./run-linux-gui.sh`.

Non è necessario riavviare il computer: gli slot vengono ricreati ad ogni
avvio della GUI da `run.sh`.

### Comandi di supporto

```bash
# Controllare i dispositivi video disponibili
ls -l /dev/video*

# Elencare i dispositivi v4l2loopback
v4l2-ctl --list-devices

# Contare gli slot v4l2loopback ATTIVI (i nodi v4l2loopback sono virtuali:
# si riconoscono dall'attributo max_openers, che le webcam reali non hanno)
for e in /sys/class/video4linux/video*; do
  [[ -e "$e/max_openers" ]] && echo "$e -> v4l2loopback"
done

# Massimo numero di dispositivi per caricamento (= voci dell'array video_nr)
cat /sys/module/v4l2loopback/parameters/video_nr
```

### Note

- Gli slot `v4l2loopback` creati da `run.sh` sono "kernel-ownati" e restano
  liberi finché non vengono assegnati a un telefono.
- Più telefoni si possono abilitare contemporaneamente senza scaricare/
  ricaricare il modulo, perché la GUI (mai) scarica `v4l2loopback` a runtime.
- Al **riavvio del computer** il modulo viene scaricato insieme al resto del
  kernel e i `/dev/videoN` creati nella sessione precedente spariscono
  (insieme allo state in `/tmp/androidcamera-v4l2/`): nessun demone li
  riattiva da solo, basta rilanciare `./run-linux-gui.sh`.

</details>

<details open>
<summary><b>EN English</b></summary>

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

</details>

<details>
<summary><b>IT Italiano</b></summary>

# AndroidCameraUsbDriver

Driver userspace che trasforma un telefono in **modalità USB Device** in una webcam V4L2 su Linux.

```
Telefono (protocollo binario ACUS su 127.0.0.1:PORT)
        │  adb forward tcp:<porta host scelta da adb> tcp:PORT
        ▼
acus_driver  ──write──►  /dev/videoN (v4l2loopback)
        │
        ▼
OBS → Video Capture Device (V4L2)
```

Non viene utilizzato HTTP. I frame viaggiano come protocollo binario **ACUS** attraverso il debug USB
(`adb forward` mappa una porta host alla porta del server del telefono). La porta host viene scelta da
adb (`adb forward tcp:0 tcp:PORT`) ed è privata per ogni istanza del driver, così più telefoni sulla
stessa porta del dispositivo non si rubano la porta host; il forward viene rimosso all'uscita.

## Build

```bash
make
# → bin/acus_driver
```

## Probe / stream

```bash
# Solo handshake (JSON su stdout)
./bin/acus_driver --probe --serial DEVICE_SERIAL --port 2743

# Alimenta un nodo loopback
./bin/acus_driver --serial DEVICE_SERIAL --port 2743 --device /dev/video2
```

Opzioni utili: `--adb PATH` (binario adb da usare; la GUI passa il proprio), `--no-forward` con
`--host HOST` per collegarsi a un server ACUS già raggiungibile. La porta predefinita è 2743.

Normalmente non lo si esegue a mano: `AndroidCameraLinuxGui` lo avvia quando si clicca **Abilita webcam** per un telefono scoperto in modalità USB Device.

</details>

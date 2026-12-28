<details open>
<summary><b>EN English</b></summary>

# AndroidCamera Webcam

Turns the phone cameras into an OBS-ready **YUV** webcam over **USB** or **IP (LAN)**.

## Features

- USB Tethering mode + virtual V4L2 webcam (recommended for OBS)
- IP / LAN mode using the Wi‑Fi address
- Rear or front camera
- 4:3 or 16:9 framing (3:4 / 9:16 in portrait), resolutions up to 4K, and orientation
- Only the resolutions and frame rates the selected camera supports are listed
- Custom phone name shown in OBS (supports multiple phones at once)
- Live preview in the app while streaming: tap to focus, pinch with two fingers to zoom
- Flash (torch) that stays on during tap-to-focus; manual focus only on lenses that can focus
- Light / dark theme and English / Italian
- Foreground notification while streaming

## Architecture

- `ui` – MainActivity and layout binding
- `service` – foreground `CameraStreamService` + notification
- `camera` – CameraX capture (YUV I420)
- `streaming` – raw YUV HTTP server (`/stream.yuv`, `/stream.info`)
- `connection` – USB / IP endpoint resolution
- `theme` / `locale` – reload colors and strings from XML
- `data` – preferences

## OBS setup (USB Tethering)

1. Connect the phone to the PC with a USB cable and **manually enable USB Tethering** on the phone  
   (Settings → Network / Connections → Hotspot & tethering → **USB Tethering**).  
   This is required for cable use (as an alternative to Wi‑Fi / IP LAN mode).
2. In the app set a unique **phone name**, resolution and FPS, then start the service (**USB Tethering** mode).
3. On the PC open `AndroidCameraLinuxGui` and click **Enable for OBS**:

```bash
cd AndroidCameraLinuxGui && ./run.sh
```

4. In OBS: **Sources → Video Capture Device (V4L2)** → select the **phone name**.

The GUI creates a v4l2loopback device labeled with that name (e.g. `/dev/video10+`) at the resolution/FPS from the app. Enable once per phone to use several phones together.

## Build & install

```bash
export ANDROID_HOME="$HOME/Android/Sdk"
./gradlew :app:installDebug
```

</details>

<details>
<summary><b>IT Italiano</b></summary>

# AndroidCamera Webcam

Trasforma le telecamere del telefono in webcam **YUV** OBS-ready tramite **USB** o **IP (LAN)**.

## Funzionalità

- Modalità Tethering USB + webcam virtuale V4L2 (consigliata per OBS)
- Modalità IP / LAN usando l'indirizzo Wi‑Fi
- Telecamera posteriore o anteriore
- Inquadratura 4:3 o 16:9 (3:4 / 9:16 in verticale), risoluzioni fino al 4K e orientamento
- Vengono elencate solo le risoluzioni e gli FPS supportati dalla telecamera scelta
- Nome telefono personalizzato mostrato in OBS (supporta più telefoni contemporaneamente)
- Anteprima live nell'app durante lo streaming: tocca per mettere a fuoco, pizzica con due dita per lo zoom
- Flash (torcia) che resta acceso durante il tap focus; messa a fuoco manuale solo sulle lenti che la supportano
- Tema chiaro/scuro e lingua inglese/italiano
- Notifica in primo piano durante lo streaming

## Architettura

- `ui` – MainActivity e binding del layout
- `service` – servizio in primo piano `CameraStreamService` + notifica
- `camera` – acquisizione CameraX (YUV I420)
- `streaming` – server HTTP raw YUV (`/stream.yuv`, `/stream.info`)
- `connection` – risoluzione endpoint USB / IP
- `theme` / `locale` – ricarica di colori e stringi da XML
- `data` – preferenze

## Configurazione OBS (USB Tethering)

1. Collega il telefono al PC con un cavo USB e **attiva manualmente il Tethering USB** sul telefono  
   (Impostazioni → Rete / Connessioni → Hotspot & tethering → **USB Tethering**).  
   Questo è richiesto per l'uso con cavo (come alternativa a Wi‑Fi / modalità IP LAN).
2. Nell'app imposta un **nome telefono** univoco, risoluzione e FPS, quindi avvia il servizio (**modalità USB Tethering**).
3. Sul PC apri `AndroidCameraLinuxGui` e clicca **Abilita per OBS**:

```bash
cd AndroidCameraLinuxGui && ./run.sh
```

4. In OBS: **Sources → Video Capture Device (V4L2)** → seleziona il **nome del telefono**.

La GUI crea un device loopback v4l2 etichettato con quel nome (es. `/dev/video10+`) alla risoluzione/FPS dell'app. Abilita una volta per telefono per usare più telefoni insieme.

## Build & install

```bash
export ANDROID_HOME="$HOME/Android/Sdk"
./gradlew :app:installDebug
```

</details>

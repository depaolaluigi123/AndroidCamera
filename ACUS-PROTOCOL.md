<details open>
<summary><b>EN English</b></summary>

# ACUS Protocol Specification

## Table of Contents

1. [What is ACUS?](#what-is-acus)
2. [Architecture and Connection Topology](#architecture-and-connection-topology)
3. [Protocol Format](#protocol-format)
   - [Connection Establishment and Handshake](#connection-establishment-and-handshake)
   - [Per-Frame Data](#per-frame-data)
4. [Android Implementation](#android-implementation)
5. [Linux Driver Implementation](#linux-driver-implementation)
6. [Python ACUS Support Module](#python-acus-support-module)
7. [ACUS Preview Proxy (HTTP/WebSocket Bridge)](#acus-preview-proxy-httpwebsocket-bridge)
8. [Discovery Integration](#discovery-integration)
9. [Key Design Decisions](#key-design-decisions)
10. [Protocol Extensions](#protocol-extensions)
    - [JPEG Compression Extension](#jpeg-compression-extension-flags-bit-0)
11. [Build Requirements](#build-requirements)

---

## What is ACUS?

**ACUS** stands for **Android Camera USB**. It is a lightweight, low-latency binary streaming protocol designed to transmit camera frames from an Android phone to a Linux PC over a USB debugging connection, without requiring HTTP, WiFi, or any network connectivity.

The primary use case is turning a phone in USB Device mode into a Linux V4L2 (Video4Linux2) webcam, consumable by applications like OBS. The phone runs an ACUS server that streams raw I420 (YUV420) frames; a Linux driver receives them via `adb forward` and writes them to a V4L2 loopback device node.

---

## Architecture and Connection Topology

```
┌─────────────────────────┐          adb forward           ┌──────────────────────┐
│  Android Phone          │  USB debug  tcp:0 -> tcp:PORT  │  Linux PC            │
│                         │ ◄─────────────────────────────────►                 │
│  ┌───────────────────┐  │                                   │  ┌─────────────┐  │
│  │ UsbDeviceStream   │  │                                   │  │ acus_driver │  │
│  │ Server (Kotlin)   │  │         ACUS binary stream        │  │ (C binary)   │  │
│  │ 127.0.0.1:PORT    │─────── localhost TCP (no network) ──► │             │  │
│  └───────────────────┘  │                                   │  └──────┬──────┘  │
│         │               │                                   │         │          │
│         │ YUV I420      │                                   │  V4L2 loopback    │
│         ▼               │                                   │  /dev/videoN      │
│  ┌───────────────────┐  │                                   │         ▼          │
│  │  FrameBroker      │  │                                   │  OBS / ffmpeg      │
│  │  (camera frames)  │  │                                   │  Video Capture     │
│  └───────────────────┘  │                                   └────────────────────┘
└─────────────────────────┘
```

**Transport chain:**
1. Phone: `FrameBroker` captures camera frames in I420 format.
2. Phone: `UsbDeviceStreamServer` binds to `127.0.0.1:PORT` (localhost only) and streams raw ACUS frames over TCP.
3. USB: `adb forward tcp:0 tcp:PORT` tunnels the TCP connection over the USB debug bridge. `tcp:0` lets adb pick a free host port, private to each driver / probe / preview connection, so phones that all listen on the same device port never share (and re-point) one host port.
4. Linux: `acus_driver` connects to that host port on `localhost`, receives ACUS frames, and writes them (I420 or JPEG) to a V4L2 loopback device (`/dev/videoN`); the forward is removed on exit.
5. Linux: Applications (OBS, ffmpeg, etc.) consume the device as a standard V4L2 webcam.

---

## Protocol Format

All multi-byte integers are in **big-endian** (network byte order). The protocol operates over a raw TCP socket.

### Connection Establishment and Handshake

The handshake is sent **once** by the Android server at the start of each connection. It is sent **after** the first camera frame has been captured, so that the `width`, `height`, and `fps` fields reflect the actual live camera parameters rather than placeholder values.

```
┌────────────┬─────────────┬───────────────────────────────┐
│ Offset     │ Size        │ Field                          │
├────────────┼─────────────┼───────────────────────────────┤
│ 0          │ 4 bytes     │ Magic bytes: "ACUS" (0x41 0x43 0x55 0x53) │
│ 4          │ 1 byte      │ Protocol version = 1           │
│ 5          │ 1 byte      │ Flags (bitmask):               │
│            │             │   bit 0: JPEG support (1 = supported) │
│            │             │   bit 1–7: Reserved            │
│ 6–7        │ 2 bytes     │ Frame width in pixels (u16 BE) │
│ 8–9        │ 2 bytes     │ Frame height in pixels (u16 BE)│
│ 10–11      │ 2 bytes     │ Target FPS (u16 BE)            │
│ 12–13      │ 2 bytes     │ Device rotation (u16 BE, degrees, 0/90/180/270) │
│ 14         │ 1 byte      │ Device name length in bytes (u8)│
│ 15 … 15+name_len-1 │ name_len bytes │ Device name (UTF-8)          │
│ 15+name_len│ 1 byte      │ JPEG quality (u8, 10–100, only if bit 0 of flags is 1) │
└────────────┴─────────────┴───────────────────────────────┘
```

**Header size:** 15 or 16 bytes + `name_len` (the JPEG quality byte is present
**iff** the JPEG flag bit is set — it is not a fixed pair).

The server always answers Protocol v1; the flags reflect what the user actually
selected in the Android app:

| User selection on the Android app | Flags byte   | Extra bytes after name           |
|----------------------------------|--------------|----------------------------------|
| YUV                              | `0x00`       | none                             |
| JPEG                             | `0x01` (JPEG) | `jpeg_quality` (1 byte)          |

Because the extra bytes are presence-driven, the client (C driver, Python
`acus_driver.probe`, preview-proxy `_read_handshake`) must read exactly the
number of bytes the flags claim — never read a fixed 1 byte unconditionally.

---

### Per-Frame Data

Each incoming frame from the camera is wrapped in an ACUS frame envelope:

```
┌────────────┬─────────────┬────────────────────────────────┐
│ Offset     │ Size        │ Field                          │
├────────────┼─────────────┼────────────────────────────────┤
│ 0          │ 4 bytes     │ Frame magic: "FRME" (0x46 0x52 0x4D 0x45) │
│ 4–7        │ 4 bytes     │ Sequence number (u32 BE, camera frame counter) │
│ 8–11       │ 4 bytes     │ Frame data size in bytes (u32 BE)     │
│ 12 … 12+size-1 │ size bytes │ Frame data (format per handshake) │
└────────────┴─────────────┴────────────────────────────────┘
```

**Frame data format** (per handshake):
- **Version 1 / I420 (YUV420) planar format** for a `width × height` frame:
  - `Y` plane: `width × height` bytes (full resolution)
  - `U` plane: `(width/2) × (height/2)` bytes (quarter resolution)
  - `V` plane: `(width/2) × (height/2)` bytes (quarter resolution)
  - **Total size:** `width × height × 3 / 2` bytes.

- **Version 1 / JPEG compressed format** (when flags bit 0 is set):
  - Single JPEG compressed frame (size varies per frame)
  - Sequence number is the same camera frame counter as for I420

**Sequence number:** this is the camera's global frame counter (`frame.sequence`), not reset per connection, so it does not start at 1 for a new client. The server sends only the latest frame, so a slow reader sees gaps (skipped frames) in the sequence; this is normal, not an error.

---

## Android Implementation

**Source file:** `AndroidCamera/app/src/main/java/com/androidcamera/webcam/streaming/UsbDeviceStreamServer.kt`

The server is implemented in Kotlin as a coroutine-based TCP server:

```kotlin
const val PROTOCOL_VERSION: Byte = 1             // ACUS Protocol v1
const val FLAG_JPEG: Int = 0x01                  // bit 0: JPEG transport
val MAGIC_ACUS: ByteArray = byteArrayOf(0x41, 0x43, 0x55, 0x53) // "ACUS"
val MAGIC_FRME: ByteArray = byteArrayOf(0x46, 0x52, 0x4D, 0x45) // "FRME"
```

**Key implementation details:**

- **Bind address:** `127.0.0.1` only — the server is never bound to a network-accessible IP. It is exclusively reachable through `adb forward`.
- **TCP_NODELAY:** Enabled on the socket to disable Nagle's algorithm, minimizing latency.
- **Deferred handshake:** The server waits for the first frame from the `FrameBroker` (in the user-selected format) before sending the handshake. This ensures the handshake reports the actual negotiated camera resolution, not a default placeholder.
- **Format-driven flags:** The flags byte is built from `StreamConfig.streamFormat` (JPEG → `FLAG_JPEG`); it is **not** a hardcoded value. A YUV user gets `flags=0x00` and no extras — the GUI then shows `format=YUV` and `JPEG q=—`.
- **Concurrent clients:** Supported via a `CopyOnWriteArrayList`. All connected clients receive every frame.
- **Framing:** After the handshake, the server writes each frame as: 12-byte header + raw frame data. The frame payload is whatever the `FrameBroker` published (I420 for YUV users, JPEG bytes for JPEG users). The client is responsible for reading exactly the announced payload size before reading the next header.
- **JPEG compression:** When `StreamConfig.streamFormat = JPEG`, the `CameraStreamController` encodes each I420 frame to JPEG at the configured quality **before** publishing to the broker; the server forwards those bytes verbatim. No re-encoding happens at the streaming layer.

---

## Linux Driver Implementation

**Source file:** `AndroidCameraUsbDriver/src/acus_driver.c`

The driver is a single C file that implements two operational modes:

### Probe Mode (`--probe`)

Performs only the handshake exchange, prints stream metadata as JSON to stdout, then exits. Handy to check by hand whether a connected phone speaks ACUS.

```bash
./acus_driver --probe --serial 0x1234 --port 2743
```

> **Keyword reference:**
> - `--probe` — "probe" mode: performs only the handshake with the ACUS server, prints the stream metadata as JSON on stdout and exits. No `/dev/videoN` is needed.
> - `--serial 0x1234` — ADB serial of the device (see `adb devices -l`), so the driver talks to the right phone when several are connected.
> - `--port 2743` — TCP port of the ACUS server on the phone (default `2743`).
> - `--adb PATH` — adb binary to use (the GUI passes its own copy).
> - `--no-forward` / `--host HOST` — skip `adb forward` and connect to `HOST:PORT` directly.

The GUI's discovery does not call the C probe: it performs the same handshake in Python (`acus_driver.probe`).

Output example (YUV — the user picked raw I420):
```json
{"deviceName":"Pixel 7","width":1920,"height":1080,"outputWidth":1920,"outputHeight":1080,"fps":30,"rotation":0,"pixelFormat":"yuv420p","format":"YUV","ready":true,"transport":"acus","protocol_version":1,"jpeg_supported":false,"jpeg_quality":0}
```

Output example (JPEG q75):
```json
{"deviceName":"Pixel 7","width":1920,"height":1080,"outputWidth":1920,"outputHeight":1080,"fps":30,"rotation":0,"pixelFormat":"mjpeg","format":"JPEG","ready":true,"transport":"acus","protocol_version":1,"jpeg_supported":true,"jpeg_quality":75}
```

The Python discovery layer accepts both snake_case (`jpeg_quality`, as the C
probe emits) and camelCase (`jpegQuality`, as the HTTP `/stream.info` endpoint
emits) spellings.

### Device Mode (`--device /dev/videoN`)

Full streaming mode:

1. Runs `adb forward tcp:0 tcp:PORT` (adb picks a free host port, private to this driver instance) to tunnel to the device's `localhost:PORT`; the forward is removed on exit.
2. Opens a TCP socket to `127.0.0.1` on the host port allocated by `adb forward tcp:0` (the phone side stays `PORT`) with `TCP_NODELAY`.
3. Reads and validates the ACUS handshake: checks for magic "ACUS" and accepts **only version 1**. Anything else is refused (returns an error / `probe` JSON absent). The flags-driven trailing bytes are read exactly as the flags claim (none or 1 byte), never a fixed pair.
4. Opens the V4L2 loopback device and ioctls `VIDIOC_S_FMT` to set the capture format to `V4L2_PIX_FMT_YUV420` (raw YUV users) or `V4L2_PIX_FMT_MJPEG` with a `V4L2_PIX_FMT_JPEG` fallback (JPEG users) at the announced resolution.
5. Reads frame envelopes in a loop: reads 12-byte header, validates "FRME" magic, reads the announced number of bytes, writes to the V4L2 device.
   - JPEG frames are passed through as-is (the loopback node is configured as MJPEG); the driver never decompresses them.
   - I420 frames must have exactly the size announced by the handshake; a different size means the phone changed resolution, and the driver exits (a new connection/handshake is needed).
6. Installs `SIGINT` and `SIGTERM` handlers (without `SA_RESTART`, so a blocked read is interrupted) for a prompt, clean shutdown.

```bash
./acus_driver --device /dev/videoX --serial 0x1234 --port 2743 [--adb /path/to/adb]
```

> **Nota:** La modalità device è la modalità completa di streaming. Il driver configura automaticamente il forward ADB, si connette al server ACUS e scrive i frame I420 sul dispositivo V4L2 specificato. Per i dettagli sulle singole keyword, vedere la sezione [Probe Mode](#probe-mode---probe) sopra.

---

## Python ACUS Support Module

**Source file:** `AndroidCameraLinuxGui/android_camera_gui/acus_driver.py`

A Python wrapper providing:

- **`probe(adb_serial, port)`** — Opens an ACUS connection, performs the handshake, returns a dict with `width`, `height`, `fps`, `rotation`, `name`, `protocol_version`, `jpeg_supported`, `jpeg_quality`. Used during device discovery.
- **`driver_path()`** — Locates the compiled `acus_driver` C binary.
- **`ensure_built()`** — Builds the C binary via `make` if not already built.
- **`parse_acus_url(url)`** — Parses URLs of the form `acus://SERIAL@HOST:PORT` (used internally by the GUI to identify ACUS transport).

---

## ACUS Preview Proxy (HTTP/WebSocket Bridge)

**Source file:** `AndroidCameraLinuxGui/android_camera_gui/acus_preview_proxy.py`

A local HTTP/WebSocket server that bridges the ACUS binary stream to browser-based preview clients. This avoids the need for a native app to view the camera feed.

**HTTP endpoints** (served on `127.0.0.1` only):

| Endpoint          | Description                                              |
|--------------------|----------------------------------------------------------|
| `GET /stream.info` | Returns JSON metadata: `{deviceName, width, height, fps, format, protocolVersion, jpegSupported, jpegQuality, …}` |
| `GET /stream.yuv`  | Continuous raw stream of the phone's frames (I420 for YUV phones; alias `/stream.video`) |
| `GET /stream.mjpeg`| Returns MJPEG stream for browser preview                 |
| `GET /acus/ws`     | WebSocket endpoint for live streaming preview            |

**Architecture:**

- An `_AcusHub` background thread manages the underlying ACUS TCP connection with automatic retry logic and timeout handling.
- Multiple proxy instances can coexist, keyed by `(adb_serial, phone_port)`.
- WebSocket clients receive live frame updates pushed from the hub, enabling a real-time browser preview with minimal latency.

---

## Discovery Integration

**Source file:** `AndroidCameraLinuxGui/android_camera_gui/discovery.py`

The device discovery system probes phones in a specific order, trying faster/more reliable transports first:

1. **ACUS (USB Device mode)** — `adb forward` + ACUS. Tried first because it works without WiFi and with USB debugging alone. If the ACUS handshake (`acus_driver.probe` in Python) succeeds, the device is marked with transport label `"USB Device (ACUS)"`.
2. **USB Tethering + HTTP** — If ACUS fails, tries the phone's HTTP server endpoint via an `adb forward` HTTP tunnel, with a fallback to direct HTTP over USB tethering.

This priority ordering means a phone connected via USB will always use the ACUS transport if available, falling back to HTTP only if ACUS is not running on the phone.

---

## Key Design Decisions

### Why a custom binary protocol instead of HTTP/RTSP?

ACUS prioritizes **low latency and minimal overhead**. HTTP adds significant per-frame overhead (headers, chunked transfer encoding) and typically requires a more complex server stack. RTSP/RTP adds network protocol complexity and is designed for multi-hop networks, not a direct localhost-to-USB tunnel. ACUS is optimized for the direct, low-latency path between the camera broker and the USB tunnel.

### Why I420 (YUV420) and not a compressed format like JPEG or H.264?

The phone is already capturing in YUV format from the camera API. Transmitting raw YUV avoids the CPU cost of encoding and the latency of compression. Raw YUV is bandwidth-hungry: 1080p@30fps needs `1920×1080×1.5 ≈ 3.1 MB per frame ≈ 750 Mbit/s`, more than USB 2.0 High Speed (480 Mbit/s); 720p@30 needs ≈ 330 Mbit/s. The phone server always sends the latest frame once the previous write completes, so on a slow link frames are simply skipped (lower effective FPS). Use JPEG or a lower resolution when the link is the bottleneck.

**Protocol v1** also optionally supports JPEG compression, useful for WiFi/LAN streaming where bandwidth is more constrained. This allows trading quality for framerate based on network conditions.

### Why localhost-only binding on Android?

Binding the ACUS server to `127.0.0.1` means it is **completely inaccessible over the network**. The only way to reach it is through the `adb forward` tunnel, which requires USB debugging authorization. This provides security through network isolation: even if the phone's IP address is known, the ACUS server cannot be contacted without physical USB access and adb authorization.

### Why V4L2 loopback?

Linux video applications (OBS, ffmpeg, Cheese, etc.) are built around the V4L2 API. Providing a `/dev/videoN` loopback device makes the Android camera appear as a standard webcam with zero integration effort — no custom SDK or plugin needed on the consumer side.

### Why big-endian byte order?

ACUS was designed to mirror network protocol conventions (big-endian / network byte order). This makes the protocol wire-format compatible with how most network tools and libraries handle multi-byte integers, simplifying debugging with tools like Wireshark or `nc`.

### Why adb forward instead of raw USB gadget?

Using `adb forward` leverages Android's existing USB debugging infrastructure, which is:
- Already authorized when USB debugging is accepted.
- Stable across Android versions (no per-device USB gadget driver needed).
- Independent of USB tethering being enabled.

The tradeoff is that `adb` adds a small per-frame overhead, but this is negligible.

---

## Protocol Extensions

### JPEG Compression Extension (Flags bit 0)

When the JPEG flag is set in the handshake:
- Frames are transmitted as JPEG compressed images instead of raw I420.
- The handshake includes the JPEG quality setting (10-100).
- This reduces bandwidth significantly at the cost of CPU for encoding and some quality loss.
- Useful for WiFi/LAN streaming where bandwidth is limited.

---

## Build Requirements

### Android side
- Android camera2 API (API 21+)
- No additional native dependencies

### Linux side
- A C compiler (gcc or clang)
- `make`
- V4L2 kernel headers (`linux/videodev2.h`)
- `adb` (passed with `--adb`; otherwise `$ANDROID_HOME`, `~/Android/Sdk/platform-tools`, `/usr/bin`, `PATH`)
- `v4l2loopback` kernel module (loaded by `run.sh`)

### Python GUI side
- Python 3.10+ (standard library + `tkinter`)
- Pillow (in-app preview; installed by `run.sh`)
- the `adb` binary (bundled copy in `android_camera_gui/bin/`, downloaded automatically when missing)

</details>

<details>
<summary><b>IT Italiano</b></summary>

# Specifica del Protocollo ACUS

## Indice

1. [Cosa è ACUS?](#cosa-è-acus)
2. [Architettura e Topologia di Connessione](#architettura-e-topologia-di-connessione)
3. [Formato del Protocollo](#formato-del-protocollo)
   - [Stabilimento della Connessione e Handshake](#stabilimento-della-connessione-e-handshake)
   - [Dati per Frame](#dati-per-frame)
4. [Implementazione Android](#implementazione-android)
5. [Implementazione del Driver Linux](#implementazione-del-driver-linux)
6. [Modulo di Supporto ACUS per Python](#modulo-di-supporto-acus-per-python)
7. [Proxy di Anteprima ACUS (Bridge HTTP/WebSocket)](#proxy-di-anteprima-acus-bridge-httpwebsocket)
8. [Integrazione nella Scoperta](#integrazione-nella-scoperta)
9. [Decisioni Chiave di Progettazione](#decisioni-chiave-di-progettazione)
10. [Estensioni del Protocollo](#estensioni-del-protocollo)
    - [Estensione di compressione JPEG](#estensione-di-compressione-jpeg-flag-bit-0)
11. [Requisiti di Build](#requisiti-di-build)

---

## Cosa è ACUS?

**ACUS** sta per **Android Camera USB**. È un protocollo binario leggero e a bassa latenza, progettato per trasmettere frame dalle telecamere di un telefono Android a un PC Linux tramite una connessione USB di debug, senza richiedere HTTP, WiFi o alcuna connettività di rete.

Il caso d'uso principale è trasformare un telefono in modalità USB Device in una webcam V4L2 (Video4Linux2) su Linux, utilizzabile da applicazioni come OBS. Il telefono esegue un server ACUS che trasmette frame I420 (YUV420) grezzi; un driver Linux li riceve tramite `adb forward` e li scrive su un nodo device loopback V4L2.

---

## Architettura e Topologia di Connessione

```
┌─────────────────────────┐          adb forward           ┌──────────────────────┐
│  Telefono Android       │  USB debug  tcp:0 -> tcp:PORT  │  PC Linux            │
│                         │ ◄─────────────────────────────────►                 │
│  ┌───────────────────┐  │                                   │  ┌─────────────┐  │
│  │ UsbDeviceStream   │  │                                   │  │ acus_driver │  │
│  │ Server (Kotlin)   │  │         Stream binario ACUS        │  │ (binario C)  │  │
│  │ 127.0.0.1:PORT    │─────── localhost TCP (nessuna rete) ──► │             │  │
│  └───────────────────┘  │                                   │  └──────┬──────┘  │
│         │               │                                   │  V4L2 loopback    │
│         │ YUV I420      │                                   │  /dev/videoN      │
│         ▼               │                                   │         ▼          │
│  ┌───────────────────┐  │                                   │  OBS / ffmpeg      │
│  │  FrameBroker      │  │                                   │  Acquisizione Video│
│  │  (frame dalla camera)│  │                                   └────────────────────┘
│  └───────────────────┘  │
└─────────────────────────┘
```

**Catena di trasporto:**
1. Telefono: `FrameBroker` acquisisce frame dalla camera in formato I420.
2. Telefono: `UsbDeviceStreamServer` si lega a `127.0.0.1:PORT` (solo localhost) e trasmette frame ACUS grezzi su TCP.
3. USB: `adb forward tcp:0 tcp:PORT` tunnella la connessione TCP sul bridge USB di debug. `tcp:0` fa scegliere ad adb una porta host libera, privata per ogni driver / sonda / connessione di anteprima, così più telefoni in ascolto sulla stessa porta del dispositivo non condividono (né ri-puntano) una stessa porta host.
4. Linux: `acus_driver` si connette a quella porta host su `localhost`, riceve frame ACUS e li scrive (I420 o JPEG) sul device loopback V4L2 (`/dev/videoN`); il forward viene rimosso all'uscita.
5. Linux: le applicazioni (OBS, ffmpeg, ecc.) consumano il device come una webcam V4L2 standard.

---

## Formato del Protocollo

Tutti gli interi multi-byte sono in **big-endian** (ordine di rete). Il protocollo opera su un socket TCP grezzo.

### Stabilimento della Connessione e Handshake

L'handshake viene inviato **una volta** dal server Android all'inizio di ogni connessione. Viene inviato **dopo** che il primo frame dalla camera è stato acquisito, in modo che i campi `width`, `height`, e `fps` riflettano i parametri effettivi della camera live anziché valori placeholder.

```
┌────────────┬─────────────┬───────────────────────────────┐
│ Offset     │ Dimensione  │Campo                          │
├────────────┼─────────────┼───────────────────────────────┤
│ 0          │ 4 byte      │ Byte magici: "ACUS" (0x41 0x43 0x55 0x53) │
│ 4          │ 1 byte      │ Versione protocollo = 1           │
│ 5          │ 1 byte      │ Flag (bitmask):               │
│            │             │   bit 0: supporto JPEG (1 = supportato) │
│            │             │   bit 1–7: Riservati            │
│ 6–7        │ 2 byte      │ Larghezza frame in pixel (u16 BE) │
│ 8–9        │ 2 byte      │ Altezza frame in pixel (u16 BE)│
│ 10–11      │ 2 byte      │ FPS target (u16 BE)            │
│ 12–13      │ 2 byte      │ Rotazione del dispositivo (u16 BE, gradi, 0/90/180/270) │
│ 14         │ 1 byte      │ Lunghezza del nome del dispositivo in byte (u8)│
│ 15 … 15+name_len-1 │ name_len byte │ Nome del dispositivo (UTF-8)          │
│ 15+name_len│ 1 byte      │ Qualità JPEG (u8, 10–100, solo se bit 0 dei flag è 1) │
└────────────┴─────────────┴───────────────────────────────┘
```

**Dimensione dell'header:** 15 o 16 byte + `name_len` (il byte di qualità JPEG è presente
**se e solo se** il bit flag JPEG è impostato — non è una coppia fissa).

Il server risponde sempre con Protocol v1; i flag riflettono ciò che l'utente ha
effettivamente selezionato nell'app Android:

| Selezione utente nell'app Android | Byte dei flag    | Byte aggiuntivi dopo il nome           |
|----------------------------------|------------------|----------------------------------------|
| YUV                              | `0x00`           | nessuno                                |
| JPEG                             | `0x01` (JPEG)    | `jpeg_quality` (1 byte)                |

Poiché i byte aggiuntivi sono determinati dai flag, il client (driver C, `acus_driver.probe` Python, proxy di anteprima `_read_handshake`) deve leggere esattamente il numero di byte che i flag dichiarano — non leggere mai 1 byte fissato.

---

### Dati per Frame

Ogni frame in entrata dalla camera è avvolto in un'astrazione ACUS:

```
┌────────────┬─────────────┬────────────────────────────────┐
│ Offset     │ Dimensione  │ Campo                          │
├────────────┼─────────────┼────────────────────────────────┤
│ 0          │ 4 byte      │ Magic frame: "FRME" (0x46 0x52 0x4D 0x45) │
│ 4–7        │ 4 byte      │ Numero di sequenza (u32 BE, contatore frame camera) │
│ 8–11       │ 4 byte      │ Dimensione dati frame in byte (u32 BE)     │
│ 12 … 12+size-1 │ size byte │ Dati frame (formato per handshake) │
└────────────┴─────────────┴────────────────────────────────┘
```

**Formato dati frame** (per handshake):
- **Versione 1 / I420 (YUV420) formato planare** per un frame `width × height`:
  - Piano Y: `width × height` byte (risoluzione completa)
  - Piano U: `(width/2) × (height/2)` byte (risoluzione ridotta a un quarto)
  - Piano V: `(width/2) × (height/2)` byte (risoluzione ridotta a un quarto)
  - **Dimensione totale:** `width × height × 3 / 2` byte.

- **Versione 1 / formato JPEG compresso** (quando bit 0 dei flag è impostato):
  - Un singolo frame JPEG compresso (dimensione variabile per frame)
  - Il numero di sequenza è lo stesso contatore di frame della camera usato per I420

**Numero di sequenza:** è il contatore globale dei frame della camera (`frame.sequence`), non azzerato a ogni connessione, quindi non parte da 1 per un nuovo client. Il server invia solo l'ultimo frame, quindi un lettore lento vede dei salti (frame saltati) nella sequenza; è normale, non un errore.

---

## Implementazione Android

**File sorgente:** `AndroidCamera/app/src/main/java/com/androidcamera/webcam/streaming/UsbDeviceStreamServer.kt`

Il server è implementato in Kotlin come un server TCP basato su coroutine:

```kotlin
const val PROTOCOL_VERSION: Byte = 1             // ACUS Protocol v1
const val FLAG_JPEG: Int = 0x01                  // bit 0: trasporto JPEG
val MAGIC_ACUS: ByteArray = byteArrayOf(0x41, 0x43, 0x55, 0x53) // "ACUS"
val MAGIC_FRME: ByteArray = byteArrayOf(0x46, 0x52, 0x4D, 0x45) // "FRME"
```

**Dettagli chiave dell'implementazione:**

- **Indirizzo di binding:** `127.0.0.1` solo — il server non è mai legato a un IP accessibile dalla rete. È raggiungibile esclusivamente attraverso `adb forward`.
- **TCP_NODELAY:** Attivato sul socket per disabilitare l'algoritmo di Nagle, minimizzando la latenza.
- **Handshake differito:** Il server attende il primo frame dal `FrameBroker` (nel formato selezionato dall'utente) prima di inviare l'handshake. Questo garantisce che l'handshake riporti la risoluzione/live camera effettiva, non valori placeholder.
- **Flag determinati dal formato:** Il byte dei flag è costruito da `StreamConfig.streamFormat` (JPEG → `FLAG_JPEG`); non è un valore hardcoded. Un utente YUV ottiene `flags=0x00` e nessun byte extra — la GUI mostra quindi `format=YUV` e `JPEG q=—`.
- **Client concorrenti:** Supportati tramite `CopyOnWriteArrayList`. Tutti i client connessi ricevono ogni frame.
- **Definizione:** Dopo l'handshake, il server scrive ogni frame come: header da 12 byte + dati grezzi del frame. Il payload del frame è ciò che il `FrameBroker` ha pubblicato (I420 per utenti YUV, byte JPEG per utenti JPEG). Il client è responsabile della lettura della dimensione esatta del payload annunciato prima di leggere il prossimo header.
- **Compressione JPEG:** Quando `StreamConfig.streamFormat = JPEG`, il `CameraStreamController` codifica ogni frame I420 in JPEG alla qualità configurata **prima** di pubblicarlo sul broker; il server inoltra quei byte verbatim. Non avviene alcuna ricodifica a livello di streaming.

---

## Implementazione del Driver Linux

**File sorgente:** `AndroidCameraUsbDriver/src/acus_driver.c`

Il driver è un singolo file C che implementa due modalità operative:

### Modalità Probe (`--probe`)

Esegue solo lo scambio dell'handshake, stampa i metadati dello stream come JSON su stdout, quindi termina. Utile per verificare a mano se un telefono connesso parla ACUS (la discovery della GUI esegue lo stesso handshake in Python, `acus_driver.probe`).

```bash
./acus_driver --probe --serial 0x1234 --port 2743
```

> **Riferimento parole chiave:**
> - `--probe` — Attiva la modalità "probe": esegue solo l'handshake con il server ACUS, stampa i metadati dello stream come JSON su stdout e termina. Non serve nessun `/dev/videoN`.
> - `--adb PATH` — Binario adb da usare (la GUI passa la propria copia).
> - `--no-forward` / `--host HOST` — Salta `adb forward` e si collega direttamente a `HOST:PORT`.
> - `--serial 0x1234` — Identificatore seriale del dispositivo ADB (ottenibile con `adb devices -l`). Permette al driver di comunicare con il telefono specifico quando più dispositivi sono connessi.
> - `--port 2743` — Porta TCP su cui il server ACUS (lato Android) è in ascolto. Il valore predefinito e consigliato è `2743`.

Esempio di output (YUV — l'utente ha scelto I420 grezzo):
```json
{"deviceName":"Pixel 7","width":1920,"height":1080,"outputWidth":1920,"outputHeight":1080,"fps":30,"rotation":0,"pixelFormat":"yuv420p","format":"YUV","ready":true,"transport":"acus","protocol_version":1,"jpeg_supported":false,"jpeg_quality":0}
```

Esempio di output (JPEG q75):
```json
{"deviceName":"Pixel 7","width":1920,"height":1080,"outputWidth":1920,"outputHeight":1080,"fps":30,"rotation":0,"pixelFormat":"mjpeg","format":"JPEG","ready":true,"transport":"acus","protocol_version":1,"jpeg_supported":true,"jpeg_quality":75}
```

Il livello di scoperta Python accetta entrambe le forme snake_case (`jpeg_quality`, come emette il probe C) e camelCase (`jpegQuality`, come emette l'endpoint HTTP `/stream.info`).

### Modalità Device (`--device /dev/videoN`)

Modalità di streaming completa:

1. Esegue `adb forward tcp:0 tcp:PORT` (adb sceglie una porta host libera, privata per questa istanza del driver) verso `localhost:PORT` sul dispositivo; il forward viene rimosso all'uscita.
2. Apre un socket TCP verso `127.0.0.1` sulla porta host allocata da `adb forward tcp:0` (lato telefono resta `PORT`) con `TCP_NODELAY`.
3. Legge e valida l'handshake ACUS: controlla la magic "ACUS" e accetta **solo versione 1**. Qualsiasi altra cosa è rifiutata (restituisce un errore / JSON probe assente). I byte finali determinati dai flag vengono letti esattamente come i flag dichiarano (nessuno o 1 byte), mai come una coppia fissa.
4. Apre il device loopback V4L2 e usa ioctl `VIDIOC_S_FMT` per impostare il formato di acquisizione su `V4L2_PIX_FMT_YUV420` (utenti YUV grezzi) o `V4L2_PIX_FMT_MJPEG` con fallback a `V4L2_PIX_FMT_JPEG` (utenti JPEG) alla risoluzione annunciata.
5. Legge le astrazioni in un ciclo: legge l'header da 12 byte, valida la magic "FRME", legge il numero di byte annunciato, scrive sul device V4L2.
   - I frame JPEG vengono passati così come sono (il nodo loopback è configurato come MJPEG); il driver non li decomprime mai.
   - I frame I420 devono avere esattamente la dimensione annunciata dall'handshake; una dimensione diversa significa che il telefono ha cambiato risoluzione e il driver termina (serve una nuova connessione/handshake).
6. Installa gestori per `SIGINT` e `SIGTERM` per un arrestro pulito.

```bash
./acus_driver --device /dev/videoX --serial 0x1234 --port 2743 [--adb /percorso/adb]
```

> **Nota:** La modalità device è la modalità completa di streaming. Il driver configura automaticamente il forward ADB, si connette al server ACUS e scrive i frame I420 sul device V4L2 specificato. Per i dettagli su singole parole chiave, vedere la sezione [Modalità Probe](#modalità-probe---probe) sopra.

---

## Modulo di Supporto ACUS per Python

**File sorgente:** `AndroidCameraLinuxGui/android_camera_gui/acus_driver.py`

Un wrapper Python che fornisce:

- **`probe(adb_serial, port)`** — Apre una connessione ACUS, esegue l'handshake, restituisce un dizionario con `width`, `height`, `fps`, `rotation`, `name`, `protocol_version`, `jpeg_supported`, `jpeg_quality`. Utilizzato durante la scoperta del dispositivo.
- **`driver_path()`** — Individua il binario C `acus_driver` compilato.
- **`ensure_built()`** — Compila il binario C tramite `make` se non è già stato compilato.
- **`parse_acus_url(url)`** — Analizza URL nella forma `acus://SERIAL@HOST:PORT` (utilizzato internamente dalla GUI per identificare il trasporto ACUS).

---

## Proxy di Anteprima ACUS (Bridge HTTP/WebSocket)

**File sorgente:** `AndroidCameraLinuxGui/android_camera_gui/acus_preview_proxy.py`

Un server HTTP/WebSocket locale che bridge il flusso binario ACUS ai client di anteprima basati su browser. Quest evita la necessità di un'app nativa per visualizzare il feed della camera.

**Endpoint HTTP** (serviti su `127.0.0.1` solo):

| Endpoint          | Descrizione                                              |
|--------------------|----------------------------------------------------------|
| `GET /stream.info` | Restituisce metadati JSON: `{deviceName, width, height, fps, format, protocolVersion, jpegSupported, jpegQuality, …}` |
| `GET /stream.yuv`  | Stream continuo dei frame del telefono (I420 per i telefoni YUV; alias `/stream.video`) |
| `GET /stream.mjpeg`| Restituisce lo stream MJPEG per anteprima nel browser                 |
| `GET /acus/ws`     | Endpoint WebSocket per l'anteprima in tempo reale            |

**Architettura:**

- Un thread di background `_AcusHub` gestisce la sottostante connessione TCP ACUS con logica di retry automatico e gestione dei timeout.
- Più istanze proxy possono coesistere, identificate per `(adb_serial, phone_port)`.
- I client WebSocket ricevono aggiornamenti dei frame in tempo reale dall'hub, permettendo un'anteprima nel browser in tempo reale con latenza minima.

---

## Integrazione nella Scoperta

**File sorgente:** `AndroidCameraLinuxGui/android_camera_gui/discovery.py`

Il sistema di scoperta del dispositivo sonda i telefoni in un ordine specifico, provando prima i trasporti più veloci/fidabili:

1. **ACUS (modalità USB Device)** — `adb forward` + ACUS. Provato per primo perché funziona senza WiFi e con solo debug USB. Se l'handshake ACUS (`acus_driver.probe` in Python) ha successo, il dispositivo viene contrassegnato con l'etichetta di trasporto `"USB Device (ACUS)"`.
2. **USB Tethering + HTTP** — Se ACUS fallisce, prova l'endpoint HTTP del server del telefono tramite un tunnel HTTP `adb forward`, con fallback all'HTTP diretto su USB tethering.

Questo ordinamento di priorità significa che un telefono collegato via USB userà sempre il trasporto ACUS se disponibile, facendo fallback all'HTTP solo se ACUS non è in esecuzione sul telefono.

---

## Decisioni Chiave di Progettazione

### Perché un protocollo binario personalizzato invece di HTTP/RTSP?

ACUS dà priorità a **bassa latenza e overhead minimo**. HTTP aggiunge overhead significativo per ogni frame (header, codifica a blocchi) e tipicamente richiede uno stack server più complesso. RTSP/RTP aggiunge complessità del protocollo di rete ed è progettato per reti multi-hop, non per un tunnel diretto localhost-to-USB. ACUS è ottimizzato per il percorso diretto e a bassa latenza tra il broker della camera e il tunnel USB.

### Perché I420 (YUV420) e non un formato compresso come JPEG o H.264?

Il telefono sta già acquisendo in formato YUV dall'API della camera. Trasmettere YUV grezzo evita il costo CPU della codifica e la latenza della compressione. Lo YUV grezzo richiede molta banda: 1080p@30fps richiede `1920×1080×1.5 ≈ 3,1 MB per frame ≈ 750 Mbit/s`, più di USB 2.0 High Speed (480 Mbit/s); 720p@30 richiede ≈ 330 Mbit/s. Il server del telefono invia sempre l'ultimo frame quando la scrittura precedente è terminata, quindi su un collegamento lento i frame vengono semplicemente saltati (FPS effettivi più bassi). Usa JPEG o una risoluzione più bassa quando il collegamento è il collo di bottiglia.

**Protocol v1** supporta inoltre opzionalmente la compressione JPEG, utile per lo streaming WiFi/LAN dove la larghezza di banda è più vincolata. Questo permette di scambiare qualità con frame rate in base alle condizioni di rete.

### Perché il binding solo su localhost sull'Android?

Legare il server ACUS a `127.0.0.1` significa che è **completamente inaccessibile dalla rete**. L'unico modo per raggiungerlo è attraverso il tunnel `adb forward`, che richiede l'autorizzazione del debug USB. Questo fornisce sicurezza attraverso l'isolamento di rete: anche se l'indirizzo IP del telefono è noto, il server ACUS non può essere contattato senza accesso USB fisico e autorizzazione adb.

### Perché il loopback V4L2?

Le applicazioni video Linux (OBS, ffmpeg, Cheese, ecc.) sono basate sull'API V4L2. Fornire un nodo dispositivo loopback `/dev/videoN` fa apparire la camera Android come una webcam standard con zero sforzo di integrazione — nessun SDK o plugin personalizzato necessario sul lato consumatore.

### Perché ordine big-endian?

ACUS è stato progettato per rispecchiare le convenzioni dei protocolli di rete (big-endian / ordine di rete). Quest rende il formato del protocollo compatibile con il modo in cui la maggior parte degli strumenti e delle librerie di rete gestisce gli interi multi-byte, semplificando il debug con strumenti come Wireshark o `nc`.

### Perché adb forward invece che un gadget USB raw?

Utilizzare `adb forward` sfrutta l'infrastruttura esistente di debug USB di Android, che è:
- Già autorizzata quando il debug USB è accettato.
- Stabile attraverso le versioni di Android (nessun driver USB gadget per dispositivo necessario).
- Indipendente dal tethering USB essere abilitato.

 Il compromesso è che `adb` aggiunge un piccolo overhead per frame, ma è trascurabile.

---

## Estensioni del Protocollo

### Estensione di compressione JPEG (Flag bit 0)

Quando il flag JPEG è impostato nell'handshake:
- I frame vengono trasmessi come immagini JPEG comprimate invece di I420 grezzi.
- L'handshake include l'impostazione della qualità JPEG (10-100).
- Questo riduce significativamente la larghezza di banda a costo di CPU per la codifica e un certo perdita di qualità.
- Utile per lo streaming WiFi/LAN dove la larghezza di banda è limitata.

---

## Requisiti di Build

### Lato Android
- API camera2 di Android (API 21+)
- Nessuna dipendenza nativa aggiuntiva

### Lato Linux
- Un compilatore C (gcc o clang)
- `make`
- Header kernel V4L2 (`linux/videodev2.h`)
- `adb` (passato con `--adb`; altrimenti `$ANDROID_HOME`, `~/Android/Sdk/platform-tools`, `/usr/bin`, `PATH`)
- modulo kernel `v4l2loopback` (caricato da `run.sh`)

### Lato GUI Python
- Python 3.10+ (libreria standard + `tkinter`)
- Pillow (anteprima in-app; installato da `run.sh`)
- il binario `adb` (copia inclusa in `android_camera_gui/bin/`, scaricata automaticamente se manca)

</details>

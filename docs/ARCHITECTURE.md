# Architecture

TurboShare has two halves that ship together:

1. **Receiver**: a Flutter app (Windows, Linux, Android). It runs an embedded HTTP server and shows a one-time QR code.
2. **Sender**: a plain HTML/CSS/JS page served by that HTTP server. It runs in any browser and needs no install.

```
 ┌──────────── receiver app (Flutter) ──────────────┐        ┌──── sender (browser) ────┐
 │  ui/  ──listens──▶  app/controller.dart          │        │  assets/web/app.js       │
 │                      ▲   (ChangeNotifier)        │        │   · heartbeat (ping)     │
 │                      │ ServerEvent stream        │  HTTP  │   · text                 │
 │  server/server.dart ─┘  ◀────────────────────────┼────────┤   · chunked uploads      │
 │   ├ sessions.dart   (one-time token, sessions)   │  LAN   └──────────────────────────┘
 │   ├ uploads.dart    (upload state)               │
 │   ├ sanitize.dart   (file names, UA labels)      │
 │   └ limits.dart     (every limit)                │
 │  storage/  ReceiveStorage                        │
 │   ├ desktop_storage.dart  (folder + rename)      │
 │   └ android_storage.dart  (MediaStore via channel)│
 └──────────────────────────────────────────────────┘
```

## Layers and rules

| Layer | May import | Must not import |
| --- | --- | --- |
| `lib/server/` | `dart:*`, `lib/storage/storage.dart` | Flutter, plugins |
| `lib/storage/` (except `android_storage.dart`), `lib/net/` | `dart:*`, `package:ffi` | Flutter |
| `lib/storage/android_storage.dart` | Flutter services, `path_provider` | — |
| `lib/app/` | everything above, plugins | UI widgets |
| `lib/ui/` | `lib/app/`, `material_ui` | server internals |

Keeping the server free of Flutter means `test/server_test.dart` runs against a real `HttpServer` with no device or engine.

## Data flow

1. On start, `AppController.init()` creates the storage and `TurboServer` and calls `start()`. The server binds `0.0.0.0:53530` (or any free port if that one is taken) and purges leftover `.part` files.
2. The UI builds the QR code from `server.pairingUrl(selectedAddress)`, which is `http://<lan-ip>:<port>/p/<token>`.
3. The server emits a `ServerEvent` for everything that happens. The controller turns those events into UI state.
4. The UI calls back into the server only through a few methods: `disconnect`, `cancelUpload` and `newPairingCode`.

## Receiving a file

```
sender                             server                                   storage
  │ POST /api/uploads {name,size}  │ validate, sanitize, check free space     │
  │───────────────────────────────▶│ create <id>.part ────────────────────────▶│ partialDir()
  │◀─────────────── 201 {id,offset}│                                          │
  │ PUT /api/uploads/<id>?offset=N │ stream to file at offset                 │
  │──────── 8 MiB chunk ──────────▶│ (never beyond declared size)             │
  │◀───────────── {offset, done}   │ when offset == size: finalize() ─────────▶│ rename / MediaStore
```

A dropped connection keeps the bytes already written. The sender asks `GET /api/uploads/<id>` for the offset and resumes from there. Finished uploads stay queryable for 10 minutes, so a retried final request still learns that the upload is `done`. Finalization runs in a serialized queue, so two uploads with the same name can't both claim the same free name.

## Presence

- The sender pings `POST /api/ping` every `pingInterval` (5 s). Any authenticated request, and any upload bytes arriving, count as contact.
- `checkPresence()` runs every second. A session silent for `presenceTimeout` (15 s) becomes offline, and a `DevicePresence` event is emitted.
- When the page closes, `pagehide` sends `POST /api/away` with `keepalive`, and the device goes offline at once. The file picker does not trigger this.
- Offline does not end the session. Sessions end after 2 h idle, when the receiver disconnects the device, or when the app stops.
- The UI hides the QR code while any device is online (`AppController.qrVisible`).

## Platform notes

- **Windows**: free space comes from `GetDiskFreeSpaceExW`. The default-route adapter comes from `GetBestInterface`, which ranks the real NIC above VirtualBox or Hyper-V adapters. The partial folder is hidden with `SetFileAttributesW`. These all use FFI; the app never calls `Process.run`, which can flash console windows from a GUI app.
- **Linux**: free space comes from `statvfs` (64-bit glibc layout) and the default route from `ip -4 route get`.
- **Android**: the minimum is API 29. Files are written to private storage, then `MainActivity.kt` copies them into `Download/TurboShare` through MediaStore. Free space comes from `StatFs`. The screen stays awake while the app is open.

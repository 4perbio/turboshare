# Agent guide

How to work on TurboShare. To *install* it for a user, follow [INSTALL.md](INSTALL.md) instead.

## What this is

The receiver is a Flutter app (Windows, Linux, Android) that shows a one-time QR code and runs an embedded HTTP server. The sender is any browser, which gets `assets/web/` (plain JS, no build step). Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before changing structure, and [docs/PROTOCOL.md](docs/PROTOCOL.md) before changing any endpoint.

## Commands

```bash
flutter pub get
dart format lib test                  # CI runs: dart format --output=none --set-exit-if-changed lib test
flutter analyze                       # must print "No issues found!"
flutter test                          # unit + real-HTTP integration tests
node --check assets/web/app.js        # sender syntax check
flutter run -d windows                # or -d linux / an Android device id
```

Run all of them before you say a change is done. CI (`.github/workflows/ci.yml`) runs the same checks on Linux and Windows, then builds Windows, Linux and Android.

## Invariants (do not break)

1. **The client is untrusted.** Every limit lives in `lib/server/limits.dart` and is enforced in `lib/server/server.dart`. The web app only *mirrors* limits it gets from `/api/hello`. A check that exists only in `app.js` is a bug.
2. **`lib/server/`, `lib/net/` and the non-Android files in `lib/storage/` never import Flutter.** Keeping them pure Dart is what lets the tests run against a real server.
3. **Never buffer an unbounded body.** Read through `_readLimited` or by streaming with byte counters.
4. **One-time QR code.** A token pairs exactly one device, then rotates. Sessions are a map, so multi-device and collaborative features stay additive.
5. **File names come only from `sanitizeFileName`.** Partial files are named by a server-generated id, and nothing overwrites an existing file.
6. **No `Process.run` in desktop GUI code on Windows** (it can flash console windows). Use FFI, as in `lib/net/win_native.dart`. On Linux, short `Process.run` calls are fine.
7. Import **`package:material_ui/material_ui.dart`**, not `package:flutter/material.dart` (deprecated since Flutter 3.47).
8. The sender page must work over **plain HTTP**. No secure-context-only APIs (`navigator.clipboard`, `crypto.randomUUID`, Wake Lock …), no external resources (the CSP is `'self'` only), and no `innerHTML` with data.

## Tests

- Server or protocol changes need a test in `test/server_test.dart`. Use the `Harness` there (a real server on loopback; `clock:` injects time).
- Pure logic goes in its own `test/*_test.dart`.
- Presence and timeouts: inject a clock and call `server.checkPresence()` or `server.sweep()` directly. Never `sleep`.

## Gotchas found the hard way

- **Windows**: `flutter build` needs **Developer Mode** (symlinks). The firewall blocks the app on **Public** networks. VirtualBox or Hyper-V adapters look like a real LAN, so `lanAddresses()` boosts the default-route interface.
- **Writing Dart sources with agent tools**: some file-writing tools turn `\uXXXX` escapes into the literal character, and the analyzer then rejects bidi characters. Build such characters from code points (see `_isInvisible` in `sanitize.dart`).
- **The mobile file picker hides the page.** Don't treat `visibilitychange → hidden` as "away"; only `pagehide` is.
- Answering 413 without reading the body makes clients see a reset, so `_readLimited` drains up to 1 MiB first.

## Releasing

Push a tag `vX.Y.Z` (and keep `version:` in `pubspec.yaml` in step). `.github/workflows/release.yml` builds and attaches `TurboShare-windows-x64.zip` (with the MSVC runtime DLLs), `TurboShare-linux-x64.tar.gz`, `TurboShare-android.apk` and `SHA256SUMS.txt`. INSTALL.md depends on these exact asset names.

## License

MIT, © 4perbio. Keep `LICENSE` and the credit line in `README.md` intact, and never remove or reword the copyright notice. New third-party code must be MIT-compatible.

## Roadmap

- Collaborative mode: several devices sharing one session, and receiver-to-sender sharing.
- Release-signed Android builds (signing key from CI secrets).
- Optional HTTPS with a pinned certificate in the QR code.

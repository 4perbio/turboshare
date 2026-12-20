# TurboShare

[![CI](https://github.com/4perbio/turboshare/actions/workflows/ci.yml/badge.svg)](https://github.com/4perbio/turboshare/actions/workflows/ci.yml)

**Send text and files from any phone or computer to your PC or Android device by scanning a QR code.** You don't install anything on the sending device, and nothing goes through the cloud.

1. Open TurboShare on the receiver (Windows, Linux or Android). It shows a QR code.
2. Scan it with a phone on the same Wi-Fi. A web page opens.
3. Paste text or pick files, as many and as large as you like. They arrive on the receiver.

## Install

### Ask your AI agent

> Install TurboShare on this computer by following https://github.com/4perbio/turboshare/blob/main/INSTALL.md

[INSTALL.md](INSTALL.md) is written so agents can follow it: exact commands, a check after every step, and clear stops wherever *you* need to click or approve something (firewall, network type, Developer Mode).

### Do it yourself

Download the build for your device from [Releases](https://github.com/4perbio/turboshare/releases/latest), or follow [INSTALL.md](INSTALL.md):

| Receiver | Download |
| --- | --- |
| Windows 10/11 x64 | `TurboShare-windows-x64.zip`: unzip and run `turboshare.exe` |
| Linux x64 | `TurboShare-linux-x64.tar.gz`: extract and run `turboshare` |
| Android 10+ | `TurboShare-android.apk` |

The first time you run it on Windows, allow **Private networks** when the firewall asks.

## Features

- **One-time QR codes.** Each code connects exactly one device, then a fresh one appears.
- **Online status.** While a device is connected, the QR code is hidden and the device shows as online. It's marked offline after 15 s without a heartbeat, and the code comes back.
- **Text with one-click Copy.** Texts over 64 KiB are sent as a `.txt` file automatically.
- **Any number of files, any size.** Uploads are chunked and resume after Wi-Fi drops, three run in parallel, and each shows progress.
- **Hardened receiver.** The sending device is never trusted; see [SECURITY.md](SECURITY.md).
- **Follows your system theme**, light or dark, on both devices.

Received files go to `Downloads/TurboShare` on desktop (you can change the folder) and to `Download/TurboShare` on Android.

## Documentation

| | |
| --- | --- |
| [INSTALL.md](INSTALL.md) | Install, step by step, for people and agents |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | How it's built |
| [docs/PROTOCOL.md](docs/PROTOCOL.md) | HTTP API between the sender page and the receiver |
| [SECURITY.md](SECURITY.md) | Threat model and reporting |
| [AGENTS.md](AGENTS.md) | Working on the code (for contributors and coding agents) |

## Develop

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d windows     # or -d linux, or an Android device
```

See [AGENTS.md](AGENTS.md) for the rules and gotchas.

## License and credits

TurboShare is open source under the [MIT License](LICENSE), © 2026 [4perbio](https://github.com/4perbio).

You're free to use, modify and redistribute it, including in commercial projects. The one condition is that you **keep the copyright notice and license text** in any copy or fork. If you build on TurboShare, a link back to this repository is appreciated.

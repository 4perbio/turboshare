# Installing TurboShare

> **For AI agents and people alike.** You can follow this file top to bottom.
> Every step has a command to run and a **✅ Check** with the expected result. Don't go on until the check passes.
> Steps marked **🧑 HUMAN** change a system or security setting, or need a click in the GUI. Stop at those, explain them to the user, and wait for them to confirm.
> Never turn off a firewall or lower security settings beyond what a step says.

Pick the path for the **receiver**, the device that shows the QR code:

| Receiver | Path | Toolchain needed |
| --- | --- | --- |
| Windows 10/11 x64 | [A. Windows (prebuilt)](#a-windows-prebuilt) | none |
| Linux x64 | [B. Linux (prebuilt)](#b-linux-prebuilt) | none |
| Android 10+ | [C. Android (prebuilt APK)](#c-android-prebuilt-apk) | none |
| Any, from source | [D. Build from source](#d-build-from-source) | Flutter |

The **sender** (the phone or PC that scans the code) needs nothing installed, only a browser on the same network.

Release assets live at `https://github.com/4perbio/turboshare/releases/latest`:
`TurboShare-windows-x64.zip`, `TurboShare-linux-x64.tar.gz`, `TurboShare-android.apk`, `SHA256SUMS.txt`.

> If the repository is private, the plain download URLs return 404. In that case use `gh release download` (shown in each section) with a GitHub account that has access.

---

## A. Windows (prebuilt)

Run in **PowerShell** (no admin needed).

**1. Download and verify**
```powershell
$tmp = Join-Path $env:TEMP 'turboshare-install'
New-Item -ItemType Directory -Force $tmp | Out-Null
if (Get-Command gh -ErrorAction SilentlyContinue) {
  gh release download --repo 4perbio/turboshare --pattern 'TurboShare-windows-x64.zip' --pattern 'SHA256SUMS.txt' --dir $tmp --clobber
} else {
  $base = 'https://github.com/4perbio/turboshare/releases/latest/download'
  Invoke-WebRequest "$base/TurboShare-windows-x64.zip" -OutFile "$tmp\TurboShare-windows-x64.zip"
  Invoke-WebRequest "$base/SHA256SUMS.txt" -OutFile "$tmp\SHA256SUMS.txt"
}
$expected = (Select-String -Path "$tmp\SHA256SUMS.txt" -Pattern 'TurboShare-windows-x64.zip').Line.Split(' ')[0]
$actual = (Get-FileHash "$tmp\TurboShare-windows-x64.zip" -Algorithm SHA256).Hash.ToLower()
"expected=$expected actual=$actual match=$($expected -eq $actual)"
```
✅ **Check:** the output ends with `match=True`. If it doesn't, stop and don't install.

**2. Install to the user's programs folder and add a Start menu shortcut**
```powershell
$dest = Join-Path $env:LOCALAPPDATA 'Programs\TurboShare'
Get-Process turboshare -ErrorAction SilentlyContinue | Stop-Process
Remove-Item -Recurse -Force $dest -ErrorAction SilentlyContinue
Expand-Archive "$tmp\TurboShare-windows-x64.zip" -DestinationPath $dest -Force
$lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\TurboShare.lnk'
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$s.TargetPath = Join-Path $dest 'turboshare.exe'; $s.WorkingDirectory = $dest; $s.Save()
Test-Path (Join-Path $dest 'turboshare.exe')
```
✅ **Check:** prints `True`.

**3. Check the network type** 🧑 HUMAN (if needed)
```powershell
Get-NetConnectionProfile | Select-Object InterfaceAlias, NetworkCategory
```
✅ **Check:** the network the PC uses to reach the router shows `Private`.
If it shows `Public`, ask the user to change it (**Settings → Network & internet → Wi-Fi/Ethernet → Network profile type → Private**), but **only if it's a trusted home or office network**. On a Public network Windows blocks incoming connections, and phones won't be able to connect.

**4. Start it and allow network access** 🧑 HUMAN
```powershell
Start-Process (Join-Path $env:LOCALAPPDATA 'Programs\TurboShare\turboshare.exe')
```
The first time it runs, Windows shows a firewall prompt. Ask the user to tick **Private networks** and click **Allow**.

✅ **Check** (wait a few seconds after launch):
```powershell
(Invoke-WebRequest 'http://127.0.0.1:53530/' -UseBasicParsing).Content -match 'TurboShare'
```
It should print `True`. If the connection is refused, port 53530 may be taken; the app then uses another port, which is shown under the QR code.

**5. End-to-end check** 🧑 HUMAN
Ask the user to scan the QR code with a phone on the same Wi-Fi. The TurboShare page should open, and the QR code on the PC should be replaced by "Online · ready to receive".

**Uninstall:** delete `%LOCALAPPDATA%\Programs\TurboShare` and the Start menu shortcut. Received files stay in `Downloads\TurboShare`.

---

## B. Linux (prebuilt)

Needs x86_64, glibc and GTK 3 (present on Ubuntu, Fedora, Debian and most other desktop distros).

**1. Download and verify**
```bash
tmp="$(mktemp -d)"
if command -v gh >/dev/null; then
  gh release download --repo 4perbio/turboshare --pattern 'TurboShare-linux-x64.tar.gz' --pattern 'SHA256SUMS.txt' --dir "$tmp"
else
  base=https://github.com/4perbio/turboshare/releases/latest/download
  curl -fL -o "$tmp/TurboShare-linux-x64.tar.gz" "$base/TurboShare-linux-x64.tar.gz"
  curl -fL -o "$tmp/SHA256SUMS.txt" "$base/SHA256SUMS.txt"
fi
(cd "$tmp" && grep 'TurboShare-linux-x64.tar.gz' SHA256SUMS.txt | sha256sum -c -)
```
✅ **Check:** prints `TurboShare-linux-x64.tar.gz: OK`. Otherwise stop.

**2. Install and add a desktop entry**
```bash
dest="$HOME/.local/share/turboshare"
rm -rf "$dest" && mkdir -p "$dest"
tar -xzf "$tmp/TurboShare-linux-x64.tar.gz" -C "$dest"
mkdir -p "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/turboshare.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=TurboShare
Comment=Receive files and text by QR code
Exec=$dest/turboshare
Terminal=false
Categories=Network;FileTransfer;
EOF
test -x "$dest/turboshare" && echo installed
```
✅ **Check:** prints `installed`. If the app later fails to start with `libgtk-3.so.0: cannot open shared object file`, install GTK 3 (`sudo apt install libgtk-3-0` or `sudo dnf install gtk3`). 🧑 HUMAN: this needs `sudo`, so ask first.

**3. Firewall** 🧑 HUMAN (only if a firewall is active)
- Ubuntu with `ufw`: `sudo ufw allow 53530/tcp` (ask the user first)
- Fedora with `firewalld`: `sudo firewall-cmd --add-port=53530/tcp --permanent && sudo firewall-cmd --reload` (ask the user first)

**4. Start it and check**
```bash
nohup "$HOME/.local/share/turboshare/turboshare" >/dev/null 2>&1 &
sleep 4; curl -fs http://127.0.0.1:53530/ | grep -q TurboShare && echo running
```
✅ **Check:** prints `running`. Then do the phone scan from step A5.

**Uninstall:** `rm -rf ~/.local/share/turboshare ~/.local/share/applications/turboshare.desktop`.

---

## C. Android (prebuilt APK)

Needs Android 10 or newer.

- **On the phone:** open the releases page, download `TurboShare-android.apk` and open it. 🧑 HUMAN: Android asks to allow installing from this source; the user must approve that.
- **From a PC with `adb`** (USB debugging on):
  ```bash
  gh release download --repo 4perbio/turboshare --pattern 'TurboShare-android.apk'   # or download it
  adb install -r TurboShare-android.apk
  ```
  ✅ **Check:** `adb install` prints `Success`.

Open **TurboShare**. Received files go to `Download/TurboShare`. The phone must be on the same Wi-Fi as the sender, or have its hotspot turned on with the sender connected to it.

> The APK is signed with a development key, so updating to a build signed with a different key needs an uninstall first.

---

## D. Build from source

**Requirements**

| | Windows | Linux | Android |
| --- | --- | --- | --- |
| Flutter | 3.50+ stable | 3.50+ stable | 3.50+ stable |
| Extra | Visual Studio 2022 (Build Tools OK) with **Desktop development with C++**; **Developer Mode on** 🧑 HUMAN | `clang cmake ninja-build pkg-config libgtk-3-dev` | Android SDK (Android Studio), JDK 21+ (Android Studio's bundled JBR works) |

**1. Get Flutter if it's missing**
```bash
flutter --version || git clone https://github.com/flutter/flutter.git -b stable --depth 1 "$HOME/flutter"
# then add $HOME/flutter/bin to PATH (on Windows, add <clone>\bin to the user PATH)
```
✅ **Check:** `flutter --version` prints `Flutter 3.50` or newer.

**2. Windows only: Developer Mode** 🧑 HUMAN
Flutter plugins need symlinks. Ask the user to open **Settings → System → For developers** and turn on **Developer Mode**. `start ms-settings:developers` opens that page.
✅ **Check:** `flutter pub get` doesn't print `Building with plugins requires symlink support`.

**3. Get the code, check it, build**
```bash
git clone https://github.com/4perbio/turboshare.git && cd turboshare
flutter pub get
flutter analyze          # ✅ "No issues found!"
flutter test             # ✅ "All tests passed!"
flutter build windows --release   # or: flutter build linux --release / flutter build apk --release
```
✅ **Check:** the build ends with `✓ Built …`, and the output is in:
- Windows: `build\windows\x64\runner\Release\` (copy the **whole folder**, not just the `.exe`)
- Linux: `build/linux/x64/release/bundle/`
- Android: `build/app/outputs/flutter-apk/app-release.apk`

Then continue with step A2/B2 using that folder instead of the downloaded archive (or `adb install` the APK).

---

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Phone shows "site can't be reached" | Firewall blocks the port, or the network is Public | A3/A4 or B3 |
| QR code points to a `192.168.56.x` / `172.x` address | Virtual adapter (VirtualBox, Hyper-V, WSL) chosen | Pick the real network in the dropdown under the QR code |
| "This code was already used" | Each QR code pairs one device only | Scan the current code; tap **Connect another device** on the receiver |
| "No network" on the receiver | No LAN connection | Connect to Wi-Fi/Ethernet or turn on the hotspot |
| `Building with plugins requires symlink support` | Windows Developer Mode is off | D2 |
| Uploads stall when the phone screen is off | Mobile browsers throttle background tabs | Keep the page open; uploads resume on their own |

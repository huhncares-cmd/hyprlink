<p align="center">
  <img src="assets/icon/hyprlink_icon.svg" width="96" height="96" alt="HyprLink icon">
</p>

<h1 align="center">HyprLink</h1>

<p align="center">
  Android companion app for Hyprland Wayland desktops, powered by <a href="https://github.com/huhncares-cmd/hyprlink-desktop">hyprlink-desktop</a>.
</p>

<p align="center">
  <code>Android</code> · <code>Flutter + Kotlin</code> · <code>TLS-Pinned</code> · <code>No Cloud / No Trackers</code> · <code>GPLv3</code>
</p>

---

Direct LAN bridge between your Android phone and your Hyprland Linux desktop. No cloud relay, no proprietary Google Play SDKs, no analytics — just your phone and your PC communicating over TLS with hardware-backed biometric 2FA.

> **For the most seamless desktop experience:** Combine HyprLink and [`hyprlink-desktop`](https://github.com/huhncares-cmd/hyprlink-desktop) with [`hyprlink-shell`](https://github.com/huhncares-cmd/hyprlink-shell) for native Quickshell top-bar integration, inline notification replies right on desktop toasts, automatic wallpaper Material-You theme sync across phone and desktop, calendar sync, and the desktop AI sidebar.

## App & Desktop Preview

<table>
  <tr>
    <td width="20%" align="center">
      <img src="assets/screenshots/phone-control.png" alt="HyprLink Control tab with Trackpad, Keyboard and Now Playing">
      <p><sub>Control · Trackpad &amp; Now Playing</sub></p>
    </td>
    <td width="20%" align="center">
      <img src="assets/screenshots/phone-macropad.png" alt="HyprLink context-aware Macro Pad, Workspaces and Desktop sliders">
      <p><sub>Macro Pad · Workspaces &amp; Volume</sub></p>
    </td>
    <td width="20%" align="center">
      <img src="assets/screenshots/phone-files.png" alt="HyprLink Files tab with Clipboard sync and File browser">
      <p><sub>Files · Clipboard &amp; File Transfer</sub></p>
    </td>
    <td width="20%" align="center">
      <img src="assets/screenshots/phone-pc.png" alt="HyprLink PC tab with live PTY Terminal and Quick Actions">
      <p><sub>PC · Live Terminal &amp; Quick Actions</sub></p>
    </td>
    <td width="20%" align="center">
      <img src="assets/screenshots/phone-assistant.png" alt="HyprLink Assistant tab with AI chat and desktop context toggles">
      <p><sub>Assistant · AI Chat &amp; Desktop Context</sub></p>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td width="54%" valign="top">
      <img src="assets/screenshots/desktop-gui.png" alt="Standalone hyprlink-desktop Qt6/QML app">
      <p align="center"><sub>Standalone Linux desktop app (<code>hyprlink gui</code>, Qt6 / QML)</sub></p>
    </td>
    <td width="46%" valign="top">
      <img src="assets/screenshots/desktop-notification.png" alt="Android notification mirrored to desktop with clickable actions">
      <p align="center"><sub>Mirrored Android notifications with quick actions, inline reply &amp; 2FA OTP copy</sub></p>
    </td>
  </tr>
</table>

## How it connects

```mermaid
sequenceDiagram
    participant Phone as HyprLink (Android)
    participant PC as hyprlink-desktop (Linux)
    PC-->>Phone: Single-use QR Code (LAN URLs, pair_token, TLS SHA-256)
    Phone->>PC: HTTPS :8765 /api/v1/pair/complete (Cert Pinned + Device/Vault PubKeys)
    Note over Phone,PC: Confirm matching 6-digit verification code on PC
    PC-->>Phone: device_id + Per-Device Session Token (AES-GCM Keystore)
    Note over Phone,PC: Vault-protected modules & Strict Vault
    Phone->>PC: Biometric Vault Key Challenge-Response
    PC-->>Phone: Time-Limited Per-Device Vault Session
```

## Features

| Tab / Module | Capabilities |
|---|---|
| **Control** | Trackpad (tap, double-tap, drag, scroll strip), keyboard input, media & PipeWire volume controls, display brightness, workspace switcher, and context-aware **Macro Pad** (auto-switches between Code, Browser, Slides, Terminal, Media + custom macros) |
| **Live Screen & Audio** | Low-latency MJPEG desktop stream with direct touch-to-click/drag, multi-monitor picker, and live PipeWire desktop audio playback |
| **Files & Clipboard** | Bidirectional live text clipboard sync (including background PC → Phone sync), toggleable image/file clipboard auto-sync, clipboard history, Android Share Sheet → `~/Downloads/HyprLink`, and scoped desktop file browser with direct open-on-phone |
| **PC (Terminal & Windows)** | Interactive login shell (`xterm` + PTY) surviving disconnects, Hyprland window focus/move/close, process monitor, and 1-tap `scrcpy` phone screen mirroring on PC |
| **Background Services** | Native Android lock-screen media controls mirroring desktop MPRIS playback, plus phone notification mirroring with direct replies, quick actions, and automatic 2FA OTP extraction |
| **Assistant Tab** | Built into [`hyprlink-desktop`](https://github.com/huhncares-cmd/hyprlink-desktop) (disabled by default until enabled in Settings); also shares live sessions with the docked sidebar in [`hyprlink-shell`](https://github.com/huhncares-cmd/hyprlink-shell) |

## Security model

1. **Out-of-Band QR Pairing & Strict TLS Pinning**: No Linux password is ever sent over the network and no certificate is blindly trusted. Scanning the desktop's single-use QR code (100% FLOSS CameraX + Apache-2.0 ZXing) pins the desktop's EC P-256 certificate SHA-256 fingerprint before the first request and verifies a matching 6-digit confirmation code on both screens.
2. **Two-Key Android Keystore Architecture**: Regular connections authenticate via an independent non-biometric **Device Key**, while Vault-protected features require a separate biometric-bound **Vault Key** (`AUTH_BIOMETRIC_STRONG | AUTH_DEVICE_CREDENTIAL`) with hardware security level detection (`StrongBox` / `TEE`).
3. **Encrypted Credential Storage & Granular Vault**: Background media and notification services store session tokens encrypted via Android Keystore (`AES-256-GCM`), never in plaintext `SharedPreferences`. Granular per-module Vault rules and the global **Strict Vault** override are enforced centrally on the desktop.
4. **Background Session Renewal**: Desktop sessions expire after 7 days (or on "sign out everywhere"). The app and its background services renew them silently with the non-biometric Device Key, only against the pinned desktop and never after you signed out. A device the desktop no longer knows wipes its stored credentials.
5. **Version Compatibility**: The app reports its version (`x.y.z` only) to the paired desktop and shows a banner when the desktop's pairing protocol or minimum versions do not match.

Full threat model and protocol: [hyprlink-desktop/docs/SECURITY.md](https://github.com/huhncares-cmd/hyprlink-desktop/blob/main/docs/SECURITY.md).

## Quick start

### 1. Install the desktop daemon on Arch Linux

```bash
git clone https://github.com/huhncares-cmd/hyprlink-desktop.git
cd hyprlink-desktop/packaging/aur && makepkg -si
systemctl --user enable --now hyprlink.service
```

Launch **HyprLink** from your app menu (or run `hyprlink gui`) to inspect the TLS fingerprint and manage paired devices.

### 2. Install HyprLink on Android

Signed APKs are attached to every [GitHub release](https://github.com/huhncares-cmd/hyprlink/releases). Release builds are **reproducible**: F-Droid's recipe ([`packaging/fdroid/`](packaging/fdroid/dev.matjeschk.hyprlink.yml)) rebuilds the same tag and verifies it byte for byte against the GitHub APK before shipping it with the developer signature.

To build from source you need exactly the Flutter version pinned in `pubspec.yaml` (`environment.flutter`, currently `3.41.6`), JDK 17, and the Android SDK with NDK `28.2.13676358` (pinned in `android/app/build.gradle.kts`, needed for byte-identical native libraries). No proprietary IDE or Google Play libraries are required:

```bash
git clone https://github.com/huhncares-cmd/hyprlink.git
cd hyprlink
flutter pub get
flutter build apk --release
```

Install the resulting APK (`build/app/outputs/flutter-apk/app-release.apk`) on your phone, open **HyprLink** on your PC (`hyprlink gui`), click **Pair Phone**, and scan the single-use QR code in the Android app.

## Android permissions

- `CAMERA` — optional, requested only when scanning the desktop pairing QR code (100% FLOSS CameraX + ZXing; manual code entry works without camera permission)
- `INTERNET`, `ACCESS_NETWORK_STATE`, `CHANGE_NETWORK_STATE` — local LAN connection, discovery, and network roaming
- `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED` — desktop media notification & background clipboard sync
- `BIND_NOTIFICATION_LISTENER_SERVICE` — mirror phone notifications, inline replies, and 2FA OTPs to the desktop
- `USE_BIOMETRIC` — hardware-backed vault unlock
- `RECORD_AUDIO` — optional voice dictation in the Assistant tab (uses Android's configured speech recognizer)

## Seamless Hyprland + Quickshell integration (`hyprlink-shell`)

Want the deepest desktop integration? Pair HyprLink and `hyprlink-desktop` with [`hyprlink-shell`](https://github.com/huhncares-cmd/hyprlink-shell) for embedded top-bar phone controls, inline notification replies, dynamic wallpaper palette sync across phone and desktop, calendar sync, and the docked AI Assistant sidebar:

<table>
  <tr>
    <td width="50%">
      <img src="assets/screenshots/dotfiles-system.png" alt="Quickshell System Popup with integrated HyprLink controls">
      <p align="center"><sub>Quickshell System Popup with native HyprLink controls &amp; paired device manager</sub></p>
    </td>
    <td width="50%">
      <img src="assets/screenshots/dotfiles-ai-sidebar.png" alt="Quickshell AI Assistant sidebar and Calendar popup">
      <p align="center"><sub>Docked AI Assistant sidebar (shared sessions with HyprLink on Android) &amp; Calendar</sub></p>
    </td>
  </tr>
</table>

## AI disclosure

This project was developed with the help of AI assistants: **Claude** (Anthropic) and **Gemini** (Google) were used for writing and refactoring code, tests, security reviews and documentation. All work was directed by the maintainer and tested on real devices. If you find a bug or a security issue, please report it like any other.

## License

- Application source code: [GNU General Public License v3.0 or later (GPL-3.0-or-later)](LICENSE)
- Bundled terminal font (`JetBrains Mono Nerd Font Mono`): [SIL Open Font License 1.1](assets/fonts/OFL.txt)

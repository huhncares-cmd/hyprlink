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
    <td width="33%" align="center">
      <img src="assets/screenshots/phone-control.png" alt="Control page: the trackpad fills the page, four panels at the bottom">
      <p><sub>Control</sub></p>
    </td>
    <td width="33%" align="center">
      <img src="assets/screenshots/phone-sheet.png" alt="Control page with the keyboard panel open">
      <p><sub>Keys, macros, workspaces</sub></p>
    </td>
    <td width="33%" align="center">
      <img src="assets/screenshots/phone-files.png" alt="Files page with the PC clipboard and the home folder">
      <p><sub>Clipboard and files</sub></p>
    </td>
  </tr>
  <tr>
    <td width="33%" align="center">
      <img src="assets/screenshots/phone-pc.png" alt="PC page with a picture of the screen and quick actions">
      <p><sub>Screen and quick actions</sub></p>
    </td>
    <td width="33%" align="center">
      <img src="assets/screenshots/phone-terminal.png" alt="Terminal of the PC on the phone">
      <p><sub>Terminal</sub></p>
    </td>
    <td width="33%" align="center">
      <img src="assets/screenshots/phone-assistant.png" alt="Assistant page asking before it runs a command">
      <p><sub>Assistant</sub></p>
    </td>
  </tr>
</table>

The app takes its colours from the wallpaper of the PC, dark or light. All pictures show an invented PC (`scripts/screenshots.sh`).

HyprLink speaks English and German. It follows the language of the phone, or the one set for HyprLink in the Android settings (Android 13 and newer). To add a language, translate [`lib/l10n/de.dart`](lib/l10n/de.dart) and [`strings.xml`](android/app/src/main/res/values-de/strings.xml); `test/l10n_test.dart` finds what is missing.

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
| **Control** | Trackpad on the whole page (tap, double-tap, hold for a right click, scroll strip). The bar below it opens one of four panels with a tap: keyboard input, context-aware **Macro Pad** (auto-switches between Code, Browser, Slides, Terminal, Media + custom macros), workspaces 1 to 10, and sound with PipeWire volume, display brightness and player |
| **Live Screen & Audio** | Low-latency MJPEG desktop stream with direct touch-to-click/drag, multi-monitor picker, and live PipeWire desktop audio playback |
| **Files & Clipboard** | Bidirectional live text clipboard sync (including background PC → Phone sync), toggleable image/file clipboard auto-sync, clipboard history, Android Share Sheet → `~/Downloads/HyprLink`, and scoped desktop file browser with direct open-on-phone |
| **PC (Terminal & Windows)** | Picture of the PC screen, quick actions, interactive login shell (`xterm` + PTY) surviving disconnects, Hyprland window focus/move/close, process monitor, and 1-tap `scrcpy` phone screen mirroring on PC |
| **Background Services** | Native Android lock-screen media controls mirroring desktop MPRIS playback, plus phone notification mirroring with direct replies, quick actions, and automatic 2FA OTP extraction |
| **Several PCs** | Pair more than one PC and switch between them with a tap on the name of the PC. Each one gets its own keys. Player, clipboard and notifications belong to the PC in use |
| **Assistant Tab** | Built into [`hyprlink-desktop`](https://github.com/huhncares-cmd/hyprlink-desktop) (off until you switch it on in the settings of the desktop app or with `hyprlink ai on`; while it is off, the tab is not shown); also shares live sessions with the docked sidebar in [`hyprlink-shell`](https://github.com/huhncares-cmd/hyprlink-shell) |

## Security model

1. **Out-of-Band QR Pairing & Strict TLS Pinning**: No Linux password is ever sent over the network and no certificate is blindly trusted. Scanning the desktop's single-use QR code (100% FLOSS CameraX + Apache-2.0 ZXing) pins the desktop's EC P-256 certificate SHA-256 fingerprint before the first request and verifies a matching 6-digit confirmation code on both screens.
2. **Two-Key Android Keystore Architecture**: Regular connections authenticate via an independent non-biometric **Device Key**, while Vault-protected features require a separate biometric-bound **Vault Key** (`AUTH_BIOMETRIC_STRONG | AUTH_DEVICE_CREDENTIAL`) with hardware security level detection (`StrongBox` / `TEE`).
3. **Encrypted Credential Storage & Granular Vault**: Background media and notification services store session tokens encrypted via Android Keystore (`AES-256-GCM`), never in plaintext `SharedPreferences`. Granular per-module Vault rules and the global **Strict Vault** override are enforced centrally on the desktop.
4. **Background Session Renewal**: Desktop sessions expire after 7 days (or on "sign out everywhere"). The app and its background services renew them silently with the non-biometric Device Key, only against the pinned desktop and never after you signed out. A device the desktop no longer knows wipes its stored credentials.
5. **Version Compatibility**: App and desktop can be updated separately: releases keep working with older versions of the other side (from 2.3.0 on), and tests hold on to that. If a break cannot be avoided, the app says at every start which side to update, and the pairing is kept. For this it reports its version (`x.y.z` only) to the paired desktop.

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

Download the signed APK from the latest [GitHub release](https://github.com/huhncares-cmd/hyprlink/releases), or build it yourself:

```bash
git clone https://github.com/huhncares-cmd/hyprlink.git
cd hyprlink
flutter pub get
flutter build apk --release
```

Install the resulting APK (`build/app/outputs/flutter-apk/app-release.apk`) on your phone, open **HyprLink** on your PC (`hyprlink gui`), click **Show QR code**, and scan the single-use QR code in the Android app.

## Android permissions

- `CAMERA` — optional, requested only when scanning the desktop pairing QR code (100% FLOSS CameraX + ZXing; manual code entry works without camera permission)
- `INTERNET`, `ACCESS_NETWORK_STATE`, `CHANGE_NETWORK_STATE` — local LAN connection, discovery, and network roaming
- `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED` — desktop media notification & background clipboard sync
- `BIND_NOTIFICATION_LISTENER_SERVICE` — mirror phone notifications, inline replies, and 2FA OTPs to the desktop
- `USE_BIOMETRIC` — hardware-backed vault unlock
- `REQUEST_INSTALL_PACKAGES` — only for updates from GitHub that you start yourself (see below); Android still asks before it installs anything

Voice dictation in the Assistant tab needs no microphone permission: it opens Android's speech recognizer, which records with its own permission and returns only the text.

### Background connection

The background service keeps player, clipboard and notifications in sync. It runs in Wi-Fi, over a cable and on the phone's own hotspot. On mobile data it sleeps and sends nothing, unless you turn on **Always run** in the settings, for example for a VPN to your home. When the PC does not answer, the pauses grow to ten minutes; a new network, the screen or the app start the next try at once.

### Updates from GitHub

Under **Settings** (the gear on every page) the app can check for a new [release](https://github.com/huhncares-cmd/hyprlink/releases), show what is new and install it.

- An app from a store like F-Droid has this switched off. You can switch it on, but updates from GitHub skip the checks of the store.
- Nothing is checked by itself unless you switch on **Check automatically** (once a day, when you open the app). The request names no phone and no version.
- The download must match the SHA-256 checksum of the release, and Android only accepts it with the same signature as the installed app. Self-built apps have another signature and cannot be updated this way.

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
- Bundled fonts: Google Sans Flex ([SIL Open Font License 1.1](assets/fonts/GoogleSansFlex-OFL.txt)) and JetBrains Mono Nerd Font Mono ([SIL Open Font License 1.1](assets/fonts/JetBrainsMono-OFL.txt)). Material Icons come with Flutter (Apache License 2.0).

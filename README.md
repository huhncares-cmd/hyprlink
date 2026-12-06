<p align="center">
  <img src="assets/icon/hyprlink_icon.svg" width="96" height="96" alt="HyprLink icon">
</p>

<h1 align="center">HyprLink</h1>

<p align="center">
  Android companion app for Hyprland Wayland desktops, powered by <a href="https://github.com/huhncares-cmd/hyprlink-desktop">hyprlink-desktop</a>.
</p>

---

HyprLink connects your Android phone directly to your Linux desktop over your local network with TLS certificate pinning, Linux PAM login, and hardware-backed 2FA. No cloud relay, no third-party accounts, and no trackers.

## Features

- **Remote Control & Macro Pad**: Touchpad, keyboard input, media & PipeWire volume controls, brightness slider, Hyprland workspace/window management, and a context-aware Macro Pad (Code, Browser, Presentation, Terminal, Media + custom macros).
- **Live Screen & Desktop Audio**: Low-latency MJPEG desktop stream with direct touch-to-click/drag, multi-monitor selection, and live PipeWire audio playback.
- **Clipboard & File Transfer**:
  - Bidirectional text clipboard sync (including background PC-to-phone sync).
  - Opt-in automatic image/file clipboard sync, plus manual one-tap pull/push and clipboard history.
  - Share files or URLs from Android's share sheet to `~/Downloads/HyprLink`, browse desktop directories, and open desktop files directly on the phone.
- **Real Terminal (PTY)**: Interactive login shell via `xterm` with persistent sessions across reconnects.
- **Phone Notifications to Desktop**: Mirrors Android notifications to the desktop with quick actions (inline reply, mark as read, archive, dismiss), automatic 2FA OTP extraction, and direct app launching via `scrcpy`.
- **Media Lock-Screen Mirror**: Background foreground service mirrors the desktop MPRIS player as a native Android media notification.
- **Optional AI Assistant Tab**: Automatically shown when enabled on the desktop (`capabilities.ai = true`), and completely hidden on standalone desktops without an AI backend.

## Security Model

1. **HTTPS with Certificate Pinning (TOFU)**: Every request runs over TLS using the desktop's self-signed EC P-256 certificate. The SHA-256 fingerprint is pinned on first login; if the IP changes across Wi-Fi networks, HyprLink roams automatically and refuses mismatched certificates.
2. **Linux Account Login (PAM)**: Authenticates against your real Linux user account and stores the signed session token encrypted via Android Keystore.
3. **Biometric Hardware Vault**: Terminal, file browser, live screen/audio, process control, and the optional AI tab are additionally gated by an EC P-256 key generated inside Android Keystore (requiring fingerprint/device lock). Pairing must be explicitly approved on the desktop using a 6-digit verification code.

## Setup

### 1. Desktop daemon

Install and start [`hyprlink-desktop`](https://github.com/huhncares-cmd/hyprlink-desktop) on your Linux machine:

```bash
hyprlink serve
```

### 2. Android app

Download the latest APK from GitHub Releases or build from source:

```bash
flutter pub get
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
```

Open HyprLink on your phone — it discovers your desktop automatically via LAN UDP broadcast (`:8766`). Verify the TLS fingerprint shown during login against `hyprlink status` on your desktop.

## Permissions & Dependencies

- **Dart dependencies**: `flutter`, `cupertino_icons`, `xterm` only (no analytics, ads, or proprietary Google Play SDKs).
- **Android permissions**:
  - `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`: local LAN connection and discovery
  - `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`: desktop media notification & background clipboard sync
  - `BIND_NOTIFICATION_LISTENER_SERVICE` (optional): mirror phone notifications and quick actions to the desktop
  - `USE_BIOMETRIC`: hardware-backed vault unlock

## License

MIT

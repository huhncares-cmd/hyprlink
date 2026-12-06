<p align="center">
  <img src="assets/icon/hyprlink_icon.svg" width="96" height="96" alt="HyprLink icon">
</p>

<h1 align="center">HyprLink</h1>

<p align="center">
  Android companion app for Hyprland Wayland desktops, powered by <a href="https://github.com/huhncares-cmd/hyprlink-desktop">hyprlink-desktop</a>.
</p>

<p align="center">
  <code>Android</code> · <code>Flutter + Kotlin</code> · <code>TLS-Pinned</code> · <code>No Cloud / No Trackers</code> · <code>MIT</code>
</p>

---

Direct LAN connection between your Android phone and your Linux desktop. No cloud relay, no proprietary Google Play SDKs, no analytics — just your phone and your PC talking over TLS with hardware-backed 2FA.

## How it connects

```mermaid
sequenceDiagram
    participant Phone as HyprLink (Android)
    participant PC as hyprlink-desktop (Linux)
    Phone->>PC: UDP :8766 HYPRLINK_DISCOVER
    PC-->>Phone: Hostname, LAN IPs, SHA-256 TLS Fingerprint
    Phone->>PC: HTTPS :8765 PAM Login (Cert Pinned)
    PC-->>Phone: Signed Session Token (Android Keystore)
    Note over Phone,PC: Sensitive tabs (Terminal, Files, Live Screen)
    Phone->>PC: Biometric EC P-256 Challenge-Response
    PC-->>Phone: Short-lived Vault Token
```

## Desktop integration preview

<table>
  <tr>
    <td width="55%" valign="top">
      <img src="assets/screenshots/desktop-notification.png" alt="Android notification mirrored to desktop with clickable actions">
      <p align="center"><sub>Android notifications mirrored to Linux with clickable quick actions (open via scrcpy, inline reply, mark as read, copy 2FA OTP)</sub></p>
    </td>
    <td width="45%" valign="top">
      <img src="assets/screenshots/desktop-panel.png" alt="Optional Quickshell desktop panel controlling HyprLink">
      <p align="center"><sub>Optional desktop shell integration (status, AI tab toggle, file/clipboard push, scrcpy)</sub></p>
    </td>
  </tr>
</table>

## Features

| Tab / Module | Capabilities |
|---|---|
| **Steuerung (Control)** | Touchpad (tap, double-tap, drag, two-finger scroll), keyboard input, media & PipeWire volume controls, display brightness, workspace switcher, and context-aware **Makro-Pad** (auto-switches between Code, Browser, Presentation, Terminal, Media + custom macros) |
| **Live-Screen & Audio** | Low-latency MJPEG desktop stream with direct touch-to-click/drag, multi-monitor picker, and live PipeWire desktop audio playback |
| **Dateien & Zwischenablage** | Bidirectional live text clipboard sync (including background PC → Phone sync), opt-in automatic image/file clipboard sync, clipboard history, Android Share Sheet → `~/Downloads/HyprLink`, and scoped desktop file browser with direct open-on-phone |
| **PC (Terminal & Windows)** | Real interactive login shell (`xterm` + PTY) surviving disconnects, Hyprland window focus/move/float/close, and process monitor |
| **Background Services** | Native Android media lock-screen notification mirroring desktop MPRIS playback; optional notification listener forwarding phone notifications + quick actions + 2FA OTPs to the desktop |
| **Optional Assistent Tab** | Automatically shown when enabled on the desktop (`capabilities.ai = true`), and completely hidden on standalone desktops without an AI backend |

## Security model

1. **HTTPS with Certificate Pinning (TOFU)**: Every request uses TLS against the desktop's self-signed EC P-256 certificate. The SHA-256 fingerprint is pinned on first login; if your desktop's IP changes on another Wi-Fi, HyprLink roams automatically and rejects mismatched certificates.
2. **Linux Account Login (PAM)**: Authenticates against your Linux user account and stores session tokens encrypted via Android Keystore.
3. **Hardware-Backed Biometric Vault**: Terminal, file manager, live screen/audio, process control, and the optional AI tab are gated by a non-exportable EC P-256 key inside Android Keystore (requiring fingerprint or device lock). Pairing must be explicitly approved on the desktop with a 6-digit verification code.

## Quick start

### 1. Start the desktop daemon

Install [`hyprlink-desktop`](https://github.com/huhncares-cmd/hyprlink-desktop) on your Linux machine:

```bash
yay -S hyprlink-desktop-git
systemctl --user enable --now hyprlink.service
```

### 2. Install the Android app

Download the release APK or build from source:

```bash
flutter pub get
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
```

Open HyprLink on your phone — it discovers your desktop automatically over LAN UDP broadcast (`:8766`). Verify the TLS fingerprint shown during login against `hyprlink status`.

## Dependencies & permissions

- **Dart packages**: `flutter`, `cupertino_icons`, `xterm` only (zero trackers, zero Google Play Services).
- **Android permissions**:
  - `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE` — local LAN connection & discovery
  - `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED` — desktop media notification & background clipboard sync
  - `BIND_NOTIFICATION_LISTENER_SERVICE` *(optional)* — mirror phone notifications and quick actions to the desktop
  - `USE_BIOMETRIC` — hardware-backed vault unlock

## License

MIT

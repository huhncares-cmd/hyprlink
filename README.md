# HyprLink (`dev.matjeschk.hyprlink`)

**HyprLink** is a modern, zero-bloat Android companion app built with Flutter that serves as a complete **KDE Connect replacement** and **Desktop Remote & Assistant Bridge** for Arch Linux + Hyprland + Quickshell desktops.

It connects directly to the Quickshell Mobile Bridge (`mobile-bridge.py`) over your local network, dynamically adopts your desktop bar's active **Material You** color scheme (`~/.config/quickshell/palette.json`), and provides kernel-level mouse/keyboard input, bidirectional file & clipboard sharing, a **2-Factor (Linux PAM + Ed25519 SSH Key)** interactive shell vault, and a synchronized desktop assistant with persistent Markdown memory (`~/ai-memory/`).

---

## ✨ Key Features

### 1. 🖱️ Kernel-Level Trackpad & Keyboard Control (`Input` Tab)
- **Multi-Gesture Trackpad**:
  - Smooth relative pointer movement powered by Linux kernel `/dev/uinput` (`REL_X`, `REL_Y`) with automatic `hyprctl` fallback.
  - Single-tap **Left Click**, double-tap **Open/Double Click**, long-press/two-finger **Right Click**, dedicated **Right-Edge Vertical Scroll Strip** (`REL_WHEEL`), and physical **Left / Middle / Right** click buttons.
  - Adjustable pointer sensitivity (`0.5x` – `3.5x`).
- **Remote Keyboard & Hyprland Shortcuts**:
  - Direct text typing to the active Wayland window (`wtype` / `/dev/uinput`).
  - Hardware key & shortcut grid (`Esc`, `Tab`, `Backspace`, `Enter`, `Space`, `Super`, Arrow keys `↑ ↓ ← →`, `Ctrl+C`, `Ctrl+V`, `Ctrl+Z`, `Alt+Tab`, `F11`) and instant Hyprland Workspace switching (`WS 1..5`).

### 2. 📁 Bidirectional File Sharing & Wayland Clipboard Sync (`Files` Tab)
- **Wayland Clipboard Sync**:
  - **Pull from PC** (`wl-paste`) directly into the phone clipboard or **Push to PC** (`wl-copy`) with one tap.
- **Phone → PC File Upload**:
  - Uses Android's native system document picker (`Intent.ACTION_OPEN_DOCUMENT`) to upload any file straight to `~/Downloads/HyprLink` on your Arch desktop, complete with a desktop notification (`notify-send`) and an optional **"Send & Open"** (`xdg-open`) action.
- **PC → Phone File Browser & Download**:
  - Browse `~/Downloads/HyprLink`, `~/Downloads`, `~/Documents`, `~/Pictures`, and `~` on your desktop.
  - Open files directly on your PC monitor or download them into your phone's `Downloads/HyprLink/` folder via Android `MediaStore`.

### 3. 🛡️ 2FA Protected Full Shell Vault & Desktop Controls (`Shell & PC` Tab)
- **Dual-Factor Cryptographic Shell Vault (`Linux PAM + Ed25519 SSH Key`)**:
  - Full interactive shell execution (`/api/v1/command`) is locked by default behind **two independent factors**:
    1. **Factor 1 — Linux PAM Account Password**: Verified against your local Arch Linux user account via PAM (`pam_authenticate`).
    2. **Factor 2 — Ed25519 SSH Key**: Verified against `~/.config/quickshell/hyprlink_shell_ed25519.pub` or `~/.ssh/authorized_keys` (displays the `SHA256:...` key fingerprint in the UI).
  - Unlocking issues a short-lived `X-Shell-Token` (`qs_shell_...`), tracks your working directory (`cwd`) across commands, and writes an audit trail to `~/.config/quickshell/shell-audit.log`.
  - Can be locked again with a single tap on **Lock**.
- **Safe Desktop & Media Quick Controls** *(work without unlocking the full shell)*:
  - PipeWire Volume (`-5%`, `Mute`, `+5%`), MPRIS Media (`Play/Pause`, `Next Track`), Quickshell Bar Reload, `hyprlock` Screen Lock, Monitor DPMS `On`, Live Wayland Screenshot capture (`grim`), and System Telemetry.

### 4. 💬 Synchronized Desktop Assistant, Step Timeline & Markdown Memory (`Assistant` Tab)
- **Real-Time Thinking & Step-by-Step Execution Log**:
  - Displays live reasoning and intermediate tool/command execution steps (`steps` & `thinking`) without overwriting previous steps.
  - Every completed assistant message preserves an expandable **Thinking & Execution Steps** timeline in the chat history.
- **Persistent Markdown Memory (`~/ai-memory/*.md`)**:
  - View, create, and delete Markdown memory files stored in `~/ai-memory/` on the desktop, which the assistant automatically loads into its context and updates when asked to remember facts or preferences.

### 5. 📡 Automatic LAN Network Scanner & Live Material You Theme Sync
- **Zero-Token LAN Discovery**:
  - Automatically scans your local `/24` subnet on port `8765` (`/api/v1/health`) and lists discovered Arch/Hyprland desktops with hostname, IP, Linux username, and ping latency (`ms`).
- **Dynamic Material You Palette**:
  - Reads the active wallpaper-derived Material You palette (`~/.config/quickshell/palette.json`) from `/api/v1/status` and `/api/v1/theme` and re-themes the entire Flutter app live.

---

## 🏗️ Architecture

```mermaid
flowchart LR
    subgraph Android["📱 HyprLink (Flutter Android)"]
        Scanner["LAN Subnet Scanner\n(:8765 /api/v1/health)"]
        Theme["Live Material You Theme\n(ValueListenableBuilder)"]
        Tabs["4 Tabs:\n• Input (Trackpad/KB)\n• Files & Clipboard\n• 2FA Shell & PC\n• Assistant & Memory"]
    end

    subgraph Arch["🖥️ Arch Linux + Hyprland + Quickshell"]
        Bridge["mobile-bridge.py\n(HTTP JSON API :8765)"]
        UInput["Kernel /dev/uinput\n+ hyprctl / wtype"]
        Vault["2FA Shell Vault\n(Linux PAM + Ed25519 SSH)"]
        Agent["ai-agent.py\n+ ~/ai-memory/*.md"]
    end

    Scanner --> Bridge
    Theme --> Bridge
    Tabs --> Bridge
    Bridge --> UInput
    Bridge --> Vault
    Bridge --> Agent
```

---

## 🚀 Building & Installing

### Prerequisites
- Flutter SDK (`^3.11.0`)
- Android SDK with Build-Tools & Platform-Tools (`adb`)
- Quickshell Mobile Bridge running on your Arch Linux desktop:
  ```bash
  python3 ~/.config/quickshell/mobile-bridge.py --serve
  ```

### Build Production APK
```bash
flutter analyze
flutter build apk --release
```
The signed release APK is output to:
```text
build/app/outputs/flutter-apk/app-release.apk
```

### Install via Wireless ADB
```bash
adb connect <PHONE_IP>:5555
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

---

## 🔒 Security Overview
- **No Hardcoded Tokens**: All API tokens and Quick Connect shortcuts have been removed from the source code. Authentication uses Linux PAM over your local network.
- **Path-Traversal Protection**: File browsing and downloads are strictly canonicalized and restricted to the user's `$HOME` directory (`~/Downloads/HyprLink` for uploads).
- **Dual-Factor Shell Isolation**: Arbitrary shell commands cannot be run with a normal session token alone — they require an explicit 2FA unlock (`Linux PAM Password + Ed25519 SSH Key`) and are logged to `~/.config/quickshell/shell-audit.log`.

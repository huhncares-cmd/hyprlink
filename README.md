# HyprLink (`dev.matjeschk.hyprlink`)

Android companion app (Flutter) for an Arch Linux + Hyprland + Quickshell desktop. It talks to the
Quickshell mobile bridge (`mobile-bridge.py`, HTTPS on port 8765) and takes over the desktop's
wallpaper-derived colour palette.

## Features

| Tab | What it does |
|---|---|
| **Steuerung** | Trackpad (tap / double tap / hold, scroll strip), mouse buttons, keyboard with special keys and shortcuts, workspace buttons, laptop volume and brightness |
| **Dateien** | Clipboard sync and history, send files to `~/Downloads/HyprLink` (optionally open them), browse and download desktop files *(vault)* |
| **PC** | Real terminal (desktop login shell in a PTY: live output, prompts, sudo, colours, fullscreen + landscape) *(vault)*, quick actions, live screen view incl. fullscreen stream with click-through *(vault)*, windows and processes, system info |
| **Assistent** | Chats with the desktop assistant: sessions, rename, search, model choice, options, Markdown memory *(vault)* |

Media: a mini player above the navigation and a full player sheet (cover, seek, transport, volume).
The desktop's playback is also mirrored as an Android media notification; tapping it opens the player.

## Security

- **Transport**: HTTPS only. The desktop uses a self-signed certificate whose SHA-256 fingerprint is
  pinned on first login (compare it with the one in the desktop's power menu).
- **Login**: Linux user + password, checked via PAM on the desktop → signed session token (30 days),
  stored encrypted with an Android Keystore key.
- **Vault** (files, shell, processes, assistant, screen view): requires a **paired phone**.
  1. The app creates an EC P-256 key in the Android Keystore. It cannot be exported and can only
     sign after fingerprint or screen-lock confirmation.
  2. The public key is sent as a pairing request. The desktop shows a notification and opens the
     power menu with a 6-digit code; the request is approved there if the code matches the app.
  3. Unlocking is challenge-response: the desktop sends a random nonce (60 s, single use), the phone
     signs it after the system prompt, the desktop verifies the signature against the paired key.
     There is no shared secret, password or SSH key involved. An unlock lasts one hour.
  4. Paired phones are listed (and can be removed) in the power menu; the app can unpair itself.
- Pairing and terminal sessions are written to an audit log on the desktop.

## Build & install

```bash
flutter analyze
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

The bridge runs on the desktop (`python3 ~/.config/quickshell/mobile-bridge.py --info` shows URL,
fingerprint and status).

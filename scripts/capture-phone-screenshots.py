#!/usr/bin/env python3
"""Interactive guided screenshot capture tool for HyprLink Android.

Walks you through each target screen on your phone, captures crisp PNGs over ADB
when you press Enter, and installs them into:
  - ~/projects/hyprlink/assets/screenshots/
  - ~/projects/hyprlink/fastlane/metadata/android/en-US/images/phoneScreenshots/
  - ~/projects/hyprlink-desktop/assets/screenshots/
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

HYPRLINK_ROOT = Path(__file__).resolve().parent.parent
DESKTOP_ROOT = HYPRLINK_ROOT.parent / "hyprlink-desktop"
APP_SHOTS = HYPRLINK_ROOT / "assets" / "screenshots"
FASTLANE_SHOTS = HYPRLINK_ROOT / "fastlane" / "metadata" / "android" / "en-US" / "images" / "phoneScreenshots"
DESKTOP_SHOTS = DESKTOP_ROOT / "assets" / "screenshots"

SHOTS = [
    (
        "phone-control.png",
        "1.png",
        "Control Tab (Top)",
        "Open HyprLink -> Control tab scrolled to the top (Trackpad + Keyboard + clean English Now Playing bar).",
    ),
    (
        "phone-macropad.png",
        "2.png",
        "Macro Pad & Media",
        "Scroll down on Control tab so Macro Pad + Workspaces + Desktop Volume/Brightness are centered.",
    ),
    (
        "phone-files.png",
        "3.png",
        "Files & Clipboard Tab",
        "Switch to Files tab. Make sure clipboard history has NO private emails/passwords (unlock vault if you want the file browser visible).",
    ),
    (
        "phone-pc.png",
        "4.png",
        "PC Tab (Terminal & Quick Actions)",
        "Switch to PC tab (showing Biometric Vault / Terminal + Quick Actions + Phone -> PC).",
    ),
    (
        "phone-assistant.png",
        "5.png",
        "Assistant Tab",
        "Switch to Assistant tab (with an English demo chat or the clean prompt suggestions screen).",
    ),
]


def detect_adb_serial() -> str:
    res = subprocess.run(["adb", "devices", "-l"], capture_output=True, text=True)
    if res.returncode != 0:
        print("Error: adb failed. Is android-tools installed?", file=sys.stderr)
        sys.exit(1)
    devices: list[str] = []
    for line in res.stdout.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device":
            devices.append(parts[0])
    if not devices:
        print("No ADB device detected. Connect USB or run `adb connect <ip>:<port>`.", file=sys.stderr)
        sys.exit(1)
    # Prefer IP:port or non-mDNS serial if multiple entries exist
    for d in devices:
        if "._adb" not in d:
            return d
    return devices[0]


def capture_png(serial: str, dest: Path) -> int:
    res = subprocess.run(["adb", "-s", serial, "exec-out", "screencap", "-p"], capture_output=True, check=True)
    if not res.stdout.startswith(b"\x89PNG"):
        raise RuntimeError("ADB screencap did not return a valid PNG (is the screen locked or protected?)")
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(res.stdout)
    return len(res.stdout)


def main() -> int:
    serial = sys.argv[1] if len(sys.argv) > 1 else detect_adb_serial()
    print(f"Using ADB device: {serial}")
    print(f"App screenshots dir:      {APP_SHOTS}")
    print(f"Fastlane screenshots dir: {FASTLANE_SHOTS}")
    if DESKTOP_ROOT.is_dir():
        print(f"Desktop repo shots dir:   {DESKTOP_SHOTS}")
    print("-" * 64)

    captured: list[str] = []
    for filename, fastlane_name, title, instruction in SHOTS:
        while True:
            print(f"\n[{title}] -> {filename}")
            print(f"  Position: {instruction}")
            choice = input("  Press [Enter] to capture, [s] to skip, [q] to quit: ").strip().lower()
            if choice == "q":
                break
            if choice == "s":
                print("  Skipped.")
                break
            try:
                target = APP_SHOTS / filename
                size = capture_png(serial, target)
                FASTLANE_SHOTS.mkdir(parents=True, exist_ok=True)
                shutil.copy2(target, FASTLANE_SHOTS / fastlane_name)
                if DESKTOP_ROOT.is_dir():
                    DESKTOP_SHOTS.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(target, DESKTOP_SHOTS / filename)
                print(f"  Captured {filename} ({size // 1024} KB)")
                again = input("  Keep this shot? [Enter = yes, r = retake]: ").strip().lower()
                if again == "r":
                    continue
                captured.append(filename)
                break
            except Exception as exc:
                print(f"  Capture failed: {exc}")
        if choice == "q":
            break

    print("\n" + "=" * 64)
    print(f"Done! Captured {len(captured)} screenshot(s): {', '.join(captured) or 'none'}")
    if captured:
        print("Next: inspect images for privacy, then commit & push both repos.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

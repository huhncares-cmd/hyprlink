#!/usr/bin/env bash
# Renders the pictures for README and F-Droid from the real app with an invented PC
# (test/support/demo_pc.dart), so no private data can end up in them.
#   scripts/screenshots.sh [picture of a PC screen]
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
WANT="$(sed -nE 's/^[[:space:]]+flutter:[[:space:]]*"?([0-9]+\.[0-9]+\.[0-9]+)"?.*/\1/p' pubspec.yaml | head -n 1)"
export FLUTTER_ROOT="$HOME/.fvm/versions/$WANT"
[[ -x "$FLUTTER_ROOT/bin/flutter" ]] || FLUTTER_ROOT="$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
export OUT SCREEN="${1:-assets/screenshots/dotfiles-system.png}" COVER="${COVER:-}"
"$FLUTTER_ROOT/bin/flutter" test --no-pub --reporter failures-only test/screens_test.dart

store=fastlane/metadata/android
mkdir -p "$store"/{en-US,de-DE}/images/phoneScreenshots
n=0
for pair in control:control control-sheet:sheet files:files pc:pc terminal:terminal assistant:assistant; do
    n=$((n + 1))
    install -m 644 "$OUT/${pair%%:*}.png" "assets/screenshots/phone-${pair##*:}.png"
    install -m 644 "$OUT/${pair%%:*}.png" "$store/en-US/images/phoneScreenshots/$n.png"
    install -m 644 "$OUT/${pair%%:*}-de.png" "$store/de-DE/images/phoneScreenshots/$n.png"
done
echo "$n pictures written to assets/screenshots and $store, there also in German"

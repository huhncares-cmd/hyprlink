#!/usr/bin/env bash
# Runs the checks of .github/workflows/ci.yml with the Flutter version pinned in pubspec.yaml.
#   scripts/ci.sh          analyze + Flutter tests
#   scripts/ci.sh --full   plus the Android unit tests (needs Java and the Android SDK)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
WANT="$(sed -nE 's/^[[:space:]]+flutter:[[:space:]]*"?([0-9]+\.[0-9]+\.[0-9]+)"?.*/\1/p' pubspec.yaml | head -n 1)"
FLUTTER="$HOME/.fvm/versions/$WANT/bin/flutter"
[[ -x "$FLUTTER" ]] || FLUTTER="$(command -v flutter || true)"
[[ -n "$FLUTTER" ]] || { echo "Flutter $WANT is missing." >&2; exit 1; }
HAVE="$("$FLUTTER" --version | sed -nE 's/^Flutter ([0-9.]+).*/\1/p')"
[[ "$HAVE" == "$WANT" ]] || { echo "GitHub builds with Flutter $WANT, this is $HAVE." >&2; exit 1; }

echo "==> dependencies"
"$FLUTTER" pub get --enforce-lockfile >/dev/null
echo "==> analyze"
"$FLUTTER" analyze --no-pub
echo "==> Flutter tests"
"$FLUTTER" test --no-pub --reporter failures-only
if [[ "${1:-}" == "--full" ]]; then
    echo "==> Android unit tests"
    "$FLUTTER" build apk --config-only --no-pub
    (cd android && ./gradlew testDebugUnitTest)
fi
echo "all checks passed"

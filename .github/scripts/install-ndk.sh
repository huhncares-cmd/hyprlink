#!/usr/bin/env bash
# Installs the NDK pinned in android/app/build.gradle.kts before Gradle runs.
#
# GitHub's Ubuntu runner image does not ship this NDK, so without this step Gradle downloads
# it (~700 MB from dl.google.com) while configuring :app, and a single dropped connection
# fails the whole build ("Failed to install the following SDK components: ndk;…").
# sdkmanager here gets several attempts, and a cached copy is used as-is.
#
#   install-ndk.sh --print   only write version=/dir= to $GITHUB_OUTPUT (for the cache key)
#   install-ndk.sh           install the NDK unless it is already complete
set -euo pipefail

gradle_file="android/app/build.gradle.kts"
version=$(sed -nE 's/^[[:space:]]*ndkVersion[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$gradle_file")
if [[ -z "$version" ]]; then
  echo "::error::No ndkVersion found in $gradle_file"
  exit 1
fi
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?ANDROID_HOME is not set}}"
dir="$sdk/ndk/$version"

if [[ "${1:-}" == "--print" ]]; then
  echo "version=$version" >> "${GITHUB_OUTPUT:-/dev/stdout}"
  echo "dir=$dir" >> "${GITHUB_OUTPUT:-/dev/stdout}"
  exit 0
fi

installed() {
  grep -qx "Pkg.Revision = $version" "$dir/source.properties" 2>/dev/null
}

if installed; then
  echo "NDK $version already installed in $dir"
  exit 0
fi

sdkmanager="$sdk/cmdline-tools/latest/bin/sdkmanager"
[[ -x "$sdkmanager" ]] || sdkmanager=$(command -v sdkmanager)

for attempt in 1 2 3 4 5; do
  echo "Installing NDK $version (attempt $attempt/5)"
  rm -rf "$dir" # a broken half-download would make sdkmanager and Gradle skip or choke
  if "$sdkmanager" --install "ndk;$version" < <(yes) > /tmp/sdkmanager.log 2>&1 && installed; then
    echo "NDK $version installed in $dir"
    exit 0
  fi
  tail -n 20 /tmp/sdkmanager.log
  sleep $((attempt * 15))
done

echo "::error::Could not install NDK $version after 5 attempts"
exit 1

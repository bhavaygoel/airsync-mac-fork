#!/usr/bin/env bash
# Selects the newest Xcode installed on the runner. The widget extension targets macOS 27,
# so the build needs the Xcode 27 SDK or later.
set -euo pipefail

newest="$(ls -d /Applications/Xcode*.app 2>/dev/null | sort -V | tail -n 1 || true)"
if [[ -z "$newest" ]]; then
  echo "No Xcode found in /Applications" >&2
  exit 1
fi
sudo xcode-select --switch "$newest/Contents/Developer"
xcodebuild -version

# The app has a Metal shader (scrcpy mirroring), and recent Xcode releases ship the Metal compiler
# as a separate download, which hosted runners don't always have.
if ! xcrun metal --version >/dev/null 2>&1; then
  echo "Downloading the Metal Toolchain"
  xcodebuild -downloadComponent MetalToolchain
fi
swift --version

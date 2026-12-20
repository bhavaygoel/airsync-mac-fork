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
swift --version

#!/bin/bash
# Selects the pinned Xcode and installs pinned XcodeGen on GitHub Actions.
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/toolchain.env

sudo xcode-select -s "/Applications/Xcode_${XCODE_VERSION}.app"

tools="$RUNNER_TEMP/tools"
mkdir -p "$tools/bin"

curl -fsSL -o "$tools/xcodegen.zip" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip"
echo "${XCODEGEN_SHA256}  $tools/xcodegen.zip" | shasum -a 256 -c -
unzip -q -o "$tools/xcodegen.zip" -d "$tools"

echo "$tools/xcodegen/bin" >> "$GITHUB_PATH"

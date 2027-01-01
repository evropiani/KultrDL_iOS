#!/bin/bash
# Makes the Xcode project of a UI test (.github/pastecheck, .github/tapcheck)
# from its project.yml, with one fixed version of XcodeGen: Homebrew's own
# checks fail on some of GitHub's Macs.
set -euo pipefail
VERSION=2.44.1
SHA256=a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73
TOOL="${RUNNER_TEMP:-/tmp}/xcodegen-$VERSION"
if [ ! -d "$TOOL" ]; then
  curl -fsSL --retry 3 -o "$TOOL.zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
  echo "$SHA256  $TOOL.zip" | shasum -a 256 -c -
  unzip -q "$TOOL.zip" -d "$TOOL"
fi
cd "$1"
"$TOOL/xcodegen/bin/xcodegen" generate

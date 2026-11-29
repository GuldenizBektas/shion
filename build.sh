#!/bin/zsh
# Builds build/Shion.app with the Xcode Command Line Tools (no Xcode project needed).
#   SHION_SDK=/path/to/MacOSX.sdk  force a specific SDK
#   SHION_SIGN_IDENTITY="name"     code-signing identity (default: "Shion Local Signing", else ad-hoc)
set -euo pipefail
cd "${0:A:h}"

command -v swiftc >/dev/null || { echo "swiftc not found. Install the tools with: xcode-select --install"; exit 1; }

# Pick an SDK the installed compiler can actually use. The default SDK can be newer than the
# compiler after partial Command Line Tools updates, so try candidates newest first.
pick_sdk() {
  local probe=$(mktemp -d)/probe.swift
  print 'import Cocoa; import WebKit; import SwiftUI' > "$probe"
  local candidates=()
  [[ -n "${SHION_SDK:-}" ]] && candidates+=("$SHION_SDK")
  candidates+=("$(xcrun --show-sdk-path 2>/dev/null || true)")
  for dir in /Library/Developer/CommandLineTools/SDKs /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs; do
    [[ -d $dir ]] && candidates+=($(ls -d $dir/MacOSX[0-9]*.sdk 2>/dev/null | sort -rV))
  done
  for sdk in $candidates; do
    [[ -d "$sdk" ]] || continue
    if swiftc -sdk "$sdk" -typecheck "$probe" >/dev/null 2>&1; then
      print -r -- "$sdk"; return 0
    fi
  done
  return 1
}

SDK=$(pick_sdk) || { echo "No macOS SDK works with this swiftc. Update the tools: softwareupdate --list"; exit 1; }
IDENTITY="${SHION_SIGN_IDENTITY:-Shion Local Signing}"
APP=build/Shion.app
echo "SDK: $SDK"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/states" "$APP/Contents/Resources/ui/fonts"

swiftc -sdk "$SDK" -target "$(uname -m)-apple-macos14.0" -swift-version 5 -O \
  Sources/Shion/*.swift -o "$APP/Contents/MacOS/Shion"

cp Resources/Info.plist "$APP/Contents/"
cp Resources/shion-hook.sh "$APP/Contents/Resources/"
# Character animations.
cp Resources/index.html design/*.svg "$APP/Contents/Resources/states/"
# Claude Design UI components (bubbles, input cards, session list).
cp Resources/ui/ui.html ui-design/shion-ui/shion-ui.css "$APP/Contents/Resources/ui/"
cp ui-design/shion-ui/fonts/* "$APP/Contents/Resources/ui/fonts/"

# A stable identity keeps the Accessibility permission across rebuilds (see scripts/setup-signing.sh).
if security find-identity 2>/dev/null | grep -q "\"$IDENTITY\""; then
  codesign --force -s "$IDENTITY" "$APP"
else
  codesign --force -s - "$APP"
  echo "note: signed ad-hoc. macOS will ask for Accessibility again after each rebuild."
  echo "      Run scripts/setup-signing.sh once to avoid that."
fi
echo "built $APP"

#!/bin/bash
set -euo pipefail

plugin_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
destination=/Applications

case "${1:-}" in
  "") ;;
  --build-only) destination="$plugin_root/build" ;;
  *) echo "Usage: $0 [--build-only]" >&2; exit 2 ;;
esac
if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [--build-only]" >&2
  exit 2
fi

if [[ "$(uname -s)" != Darwin ]]; then
  echo "This plugin requires macOS 15 or later." >&2
  exit 1
fi

sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
if [[ "${sdk_version%%.*}" -lt 15 ]]; then
  echo "Install Xcode or Command Line Tools with the macOS 15 SDK or later." >&2
  exit 1
fi

app_name='Antigravity Computer Use.app'
staging="$(mktemp -d "${TMPDIR:-/tmp}/antigravity-build.XXXXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
app="$staging/$app_name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$staging/cache"
cp "$plugin_root/assets/Info.plist" "$app/Contents/Info.plist"
cp "$plugin_root/visual-config.json" "$app/Contents/Resources/visual-config.json"

xcrun --sdk macosx swiftc \
  -target "$(uname -m)-apple-macosx15.0" \
  -module-cache-path "$staging/cache" \
  -O \
  "$plugin_root/src/main.swift" \
  "$plugin_root/src/LiveStage120Hz.swift" \
  "$plugin_root/src/ScreenRecorder.swift" \
  -o "$app/Contents/MacOS/AntigravityComputerUse"

/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"

target="$destination/$app_name"
if [[ -L "$target" || ( -e "$target" && ! -d "$target" ) ]]; then
  echo "Expected an app directory at $target." >&2
  exit 1
fi

copy_as_installer() {
  if [[ "$destination" == /Applications && ! -w "$destination" ]]; then
    sudo "$@"
  else
    "$@"
  fi
}

copy_as_installer mkdir -p "$destination"
incoming="$(copy_as_installer mktemp -d "$destination/.antigravity-install.XXXXXXXX")"

cleanup() {
  rm -rf -- "$staging"
  if copy_as_installer test ! -e "$incoming/previous.app"; then
    copy_as_installer rm -rf -- "$incoming"
  fi
}
trap cleanup EXIT

# Stage and verify a fresh copy before moving aside the previous bundle.
# Copying over an existing bundle can carry forward obsolete files or Finder metadata.
copy_as_installer /usr/bin/ditto --norsrc --noextattr "$app" "$incoming/$app_name"
copy_as_installer /usr/bin/codesign --verify --strict "$incoming/$app_name"

if [[ -d "$target" ]]; then
  copy_as_installer mv "$target" "$incoming/previous.app"
fi
if ! copy_as_installer mv "$incoming/$app_name" "$target"; then
  if [[ ! -e "$target" ]] && copy_as_installer test -d "$incoming/previous.app"; then
    copy_as_installer mv "$incoming/previous.app" "$target"
  fi
  exit 1
fi
/usr/bin/codesign --verify --strict "$target"
copy_as_installer rm -rf -- "$incoming/previous.app"
printf '%s\n' "$target"

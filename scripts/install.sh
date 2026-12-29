#!/bin/bash
# Install a published Dictator release build without Xcode, Homebrew, or sudo.
set -euo pipefail

version="${1:-latest}"
if [[ "$(printf '%s' "$version" | tr '[:upper:]' '[:lower:]')" == "latest" ]]; then
  feed="$(curl --fail --silent --show-error --location --retry 3 --connect-timeout 20 \
    "https://github.com/JordiPosthumus/Dictator/releases.atom")" || {
    echo "Could not reach GitHub to find the latest Dictator release. Check your connection and try again, or install a fixed version: bash install.sh 1.1.0" >&2
    exit 1
  }
  tag="$(printf '%s\n' "$feed" | grep -m1 'releases/tag/' | sed -n 's|.*releases/tag/\(v[0-9][0-9.]*\)".*|\1|p')"
  if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Could not determine the latest Dictator release. Install a fixed version instead: bash install.sh 1.1.0" >&2
    exit 1
  fi
  version="${tag#v}"
  echo "Latest Dictator release: $version"
fi
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
  echo "Usage: bash install.sh VERSION (for example, 1.1.0)" >&2
  exit 1
fi
if [[ "$(uname -s)" != Darwin ]] || [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" != 1 ]]; then
  echo "Dictator requires an Apple Silicon Mac (M1 or newer)." >&2
  exit 1
fi
os_major="$(sw_vers -productVersion | cut -d. -f1)"
if (( os_major < 14 )); then
  echo "Dictator requires macOS 14 or newer." >&2
  exit 1
fi
if pgrep -x Dictator >/dev/null; then
  echo "Quit Dictator from its menu bar icon, then run this command again." >&2
  exit 1
fi

destination="/Applications"
if [[ -d "$HOME/Applications/Dictator.app" && ! -d /Applications/Dictator.app ]]; then
  destination="$HOME/Applications"
elif [[ ! -w /Applications && ! -d /Applications/Dictator.app ]]; then
  destination="$HOME/Applications"
fi
mkdir -p "$destination"
if [[ ! -w "$destination" ]]; then
  echo "You don’t have permission to replace $destination/Dictator.app. Ask this Mac’s administrator to install it." >&2
  exit 1
fi

download="$(mktemp -d "${TMPDIR:-/tmp}/dictator-download.XXXXXX")"
staging=""
cleanup() {
  rm -rf "$download"
  if [[ -n "$staging" ]]; then rm -rf "$staging"; fi
}
trap cleanup EXIT
archive="Dictator-$version.zip"
release="https://github.com/JordiPosthumus/Dictator/releases/download/v$version"
echo "Downloading Dictator ${version}..."
curl --fail --location --retry 3 --connect-timeout 20 "$release/$archive" -o "$download/$archive"
curl --fail --silent --show-error --location --retry 3 "$release/SHA256SUMS" -o "$download/SHA256SUMS"
expected="$(awk -v name="$archive" '$2 == name { print $1 }' "$download/SHA256SUMS")"
actual="$(shasum -a 256 "$download/$archive" | awk '{ print $1 }')"
if [[ ! "$expected" =~ ^[a-f0-9]{64}$ || "$actual" != "$expected" ]]; then
  echo "Download verification failed. Your existing app was not changed." >&2
  exit 1
fi
ditto -x -k "$download/$archive" "$download/extracted"
app="$download/extracted/Dictator.app"
xattr -cr "$app" 2>/dev/null || true
codesign --verify --deep --strict "$app"
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" != com.jordiposthumus.dictator ||
      "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" != "$version" ]]; then
  echo "The downloaded app does not match the requested release." >&2
  exit 1
fi

staging="$(mktemp -d "$destination/.Dictator-install.XXXXXX")"
ditto "$app" "$staging/Dictator.app"
codesign --verify --deep --strict "$staging/Dictator.app"
if pgrep -x Dictator >/dev/null; then
  echo "Dictator is now running. Quit it before trying the installation again." >&2
  exit 1
fi
target="$destination/Dictator.app"
backup=""
if [[ -e "$target" ]]; then
  backup="$HOME/Library/Application Support/Dictator.noindex/backups/$(date +%Y-%m-%d_%H%M%S)-install-$version.noindex"
  mkdir -p "$(dirname "$backup")"
  mkdir "$backup"
  mv "$target" "$backup/Dictator.app"
fi
if ! mv "$staging/Dictator.app" "$target"; then
  if [[ -n "$backup" ]]; then mv "$backup/Dictator.app" "$target"; fi
  echo "Installation failed; the previous app was restored." >&2
  exit 1
fi
echo "Installed Dictator $version in $destination."
open "$target"

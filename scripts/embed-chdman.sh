#!/bin/bash
# Xcode build phase: puts chdman (Homebrew's rom-tools, GPL-2.0) inside Relic.app so converting discs to CHD
# needs nothing installed. Its Homebrew dylibs go to Contents/Frameworks, rewired with install_name_tool,
# each signed like the app. Without chdman on the build machine: a warning for Debug, an error for Release.
set -euo pipefail

APP="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
SOURCE="$(command -v chdman || true)"
[ -z "$SOURCE" ] && [ -x /opt/homebrew/bin/chdman ] && SOURCE=/opt/homebrew/bin/chdman
if [ -z "$SOURCE" ]; then
  if [ "${CONFIGURATION}" = "Release" ]; then
    echo "error: chdman not found: brew install rom-tools"; exit 1
  fi
  echo "warning: chdman not found (brew install rom-tools): this build converts discs only with a chdman on PATH"
  exit 0
fi

HELPERS="$APP/Contents/Helpers"
FRAMEWORKS="$APP/Contents/Frameworks"
# Already there from a previous build: touching it again would break the app's seal on incremental builds.
if [ "$HELPERS/chdman" -nt "$(realpath "$SOURCE")" ] && [ -f "$APP/Contents/Resources/chdman-COPYING.txt" ]; then
  echo "Embedded chdman already up to date"; exit 0
fi
mkdir -p "$HELPERS" "$FRAMEWORKS"
cp -f "$(realpath "$SOURCE")" "$HELPERS/chdman"
chmod u+w "$HELPERS/chdman"
# GPL: the license travels with the binary (MAME's source: https://github.com/mamedev/mame).
COPYING="$(dirname "$(realpath "$SOURCE")")/../COPYING"
[ -f "$COPYING" ] && cp -f "$COPYING" "$APP/Contents/Resources/chdman-COPYING.txt"

# Copies every non-system dylib a binary links to, then the dylibs' own, and points the links inside the app.
relink() {
  local binary="$1" prefix="$2"
  { otool -L "$binary" | tail -n +2 | awk '{print $1}' | grep -E '^/(opt/homebrew|usr/local)/' || true; } | while read -r lib; do
    local name; name="$(basename "$lib")"
    if [ ! -f "$FRAMEWORKS/$name" ]; then
      cp -f "$(realpath "$lib")" "$FRAMEWORKS/$name"
      chmod u+w "$FRAMEWORKS/$name"
      install_name_tool -id "@rpath/$name" "$FRAMEWORKS/$name" 2>/dev/null
      relink "$FRAMEWORKS/$name" "@loader_path"
    fi
    install_name_tool -change "$lib" "$prefix/$name" "$binary" 2>/dev/null
  done
}
relink "$HELPERS/chdman" "@executable_path/../Frameworks"

IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
for f in "$FRAMEWORKS"/lib*.dylib "$HELPERS/chdman"; do
  codesign --force --sign "$IDENTITY" "$f"
done
# chdman prints its version and exits 1 without arguments: run it once to prove it loads from the app.
version="$("$HELPERS/chdman" 2>&1 | head -1 || true)"
case "$version" in *chdman*) echo "Embedded $version" ;; *) echo "error: embedded chdman doesn't start: $version"; exit 1 ;; esac

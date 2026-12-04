#!/usr/bin/env bash
# Prints the folder holding Sparkle's command-line tools (generate_keys, sign_update),
# resolving the Sparkle package into build/spm first.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d Relic.xcodeproj ] || xcodegen generate >/dev/null
xcodebuild -resolvePackageDependencies -project Relic.xcodeproj -clonedSourcePackagesDirPath build/spm >/dev/null
echo "$PWD/build/spm/artifacts/sparkle/Sparkle/bin"

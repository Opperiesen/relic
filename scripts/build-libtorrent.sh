#!/usr/bin/env bash
# Builds RelicTorrent.xcframework: libtorrent (static) + OpenSSL (static) + the C facade in Packages/RelicCore/Native.
# Needs: brew install cmake ninja boost openssl@3
set -euo pipefail

LT_VERSION="${LT_VERSION:-2.1.3}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/.build-vendor"
OUT="$ROOT/Packages/RelicCore/Vendor/RelicTorrent.xcframework"
BREW="$(brew --prefix)"
OPENSSL="$BREW/opt/openssl@3"
BOOST="$BREW/opt/boost"
MACOS_MIN=26.0

mkdir -p "$WORK"
cd "$WORK"
if [ ! -d "libtorrent-rasterbar-$LT_VERSION" ]; then
  curl -fsSL "https://github.com/arvidn/libtorrent/releases/download/v$LT_VERSION/libtorrent-rasterbar-$LT_VERSION.tar.gz" | tar xz
fi

cmake -S "libtorrent-rasterbar-$LT_VERSION" -B lt-build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOS_MIN \
  -DCMAKE_CXX_STANDARD=17 \
  -DBUILD_SHARED_LIBS=OFF \
  -Ddeprecated-functions=OFF \
  -Dwebtorrent=OFF \
  -DOPENSSL_ROOT_DIR="$OPENSSL" -DOPENSSL_USE_STATIC_LIBS=ON \
  -DBoost_ROOT="$BOOST" \
  -DCMAKE_INSTALL_PREFIX="$WORK/lt-install"
cmake --build lt-build
cmake --install lt-build

# C facade
# Same defines as the libtorrent build, or the ABI won't match.
LT_CFLAGS="$(sed -n 's/^Cflags: //p' "$WORK/lt-install/lib/pkgconfig/libtorrent-rasterbar.pc" | sed "s|\${prefix}|$WORK/lt-install|g; s|\${includedir}|$WORK/lt-install/include|g")"
# shellcheck disable=SC2086
clang++ -std=c++17 -O2 -arch arm64 -mmacosx-version-min=$MACOS_MIN $LT_CFLAGS \
  -I"$BOOST/include" -I"$OPENSSL/include" \
  -c "$ROOT/Packages/RelicCore/Native/relic_torrent.cpp" -o relic_torrent.o

libtool -static -o libRelicTorrent.a relic_torrent.o \
  "$WORK/lt-install/lib/libtorrent-rasterbar.a" "$OPENSSL/lib/libssl.a" "$OPENSSL/lib/libcrypto.a"

rm -rf headers && mkdir headers
cp "$ROOT/Packages/RelicCore/Native/relic_torrent.h" headers/
printf 'module RelicTorrent {\n  header "relic_torrent.h"\n  export *\n}\n' > headers/module.modulemap

rm -rf "$OUT"
xcodebuild -create-xcframework -library libRelicTorrent.a -headers headers -output "$OUT"
echo "Built $OUT"

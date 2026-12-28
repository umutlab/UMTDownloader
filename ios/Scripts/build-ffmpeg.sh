#!/bin/bash
# Builds ffmpeg-kit-next (LGPLv3 configuration) into ios/Vendor. Needs macOS, Xcode 26 and:
#   brew install autoconf automake libtool pkg-config nasm gnu-sed
set -euo pipefail

VERSION=v9.0.2
COMMIT=9f04bf1e3c97def70b98e198cb80a57b43ef5b45
VENDOR="$(cd "$(dirname "$0")/.." && pwd)/Vendor"
SOURCE="${FFMPEG_BUILD_DIR:-$VENDOR/build/ffmpeg-kit-next}"

if [ ! -d "$SOURCE" ]; then
  git clone --quiet --depth 1 --branch "$VERSION" https://github.com/arthenica/ffmpeg-kit-next "$SOURCE"
fi
[ "$(git -C "$SOURCE" rev-parse HEAD)" = "$COMMIT" ] || { echo "Unexpected ffmpeg-kit-next commit" >&2; exit 1; }

cd "$SOURCE"
SED="$(brew --prefix gnu-sed)/bin/gsed"
export SED
./ios.sh -x --target=17.0 \
  --disable-arch-arm64e --disable-arch-x86-64 \
  --disable-arch-arm64-mac-catalyst --disable-arch-x86-64-mac-catalyst \
  --enable-lib-ios-zlib --enable-lib-ios-bzip2 --enable-lib-ios-audiotoolbox --enable-lib-ios-videotoolbox \
  --enable-lib-openssl --enable-lib-lame ||
  { tail -n 200 build.log >&2; exit 1; }

mkdir -p "$VENDOR"
for framework in prebuilt/bundle-apple-xcframework-ios-*/*.xcframework; do
  rm -rf "${VENDOR:?}/$(basename "$framework")"
  cp -R "$framework" "$VENDOR/"
done

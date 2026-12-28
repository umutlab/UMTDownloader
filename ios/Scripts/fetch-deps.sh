#!/bin/bash
# Downloads the pinned Python runtime and packages into ios/Vendor. Needs Python 3.14 on the PATH.
set -euo pipefail

PYTHON_BUILD=3.14-b16
PYTHON_ARCHIVE=Python-3.14-iOS-support.b16.tar.gz
PYTHON_SHA256=6325ff19b7ec06d0d90b882903d24000ff6935f1e8936674a100c6115cca26f2
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
VENDOR="$SCRIPTS/../Vendor"

# The bytecode compiled below only loads in the same Python version.
python3.14 --version
mkdir -p "$VENDOR"
cd "$VENDOR"

if [ ! -d Python.xcframework ]; then
  curl -fsSL --retry 3 -o "$PYTHON_ARCHIVE" \
    "https://github.com/beeware/Python-Apple-support/releases/download/$PYTHON_BUILD/$PYTHON_ARCHIVE"
  echo "$PYTHON_SHA256  $PYTHON_ARCHIVE" | shasum -a 256 -c -
  tar xzf "$PYTHON_ARCHIVE" Python.xcframework
  rm "$PYTHON_ARCHIVE"
  # Desktop-only parts of the standard library.
  (cd Python.xcframework/lib/python3.14 && rm -rf test idlelib tkinter turtledemo ensurepip pydoc_data)
fi

rm -rf packages
python3.14 -m pip install --quiet --disable-pip-version-check --no-deps --require-hashes \
  --only-binary :all: --platform any --implementation py --abi none --python-version 3.14 \
  -r "$SCRIPTS/requirements.txt" --target packages
rm -rf packages/bin packages/share

# The app bundle is read-only, so ship bytecode instead of compiling at every launch.
python3.14 -m compileall -q --invalidation-mode unchecked-hash packages Python.xcframework/lib/python3.14

#!/bin/sh
# Builds the default core for Apple silicon and Intel. PHOTON_ARCHS=arm64 builds only one of them.
set -eu
FLAGS="-mmacosx-version-min=26.0"
for arch in ${PHOTON_ARCHS:-arm64 x86_64}; do FLAGS="$FLAGS -arch $arch"; done

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
OUTPUT=${1:-"$ROOT/build/PhotonCore"}
mkdir -p "$(dirname "$OUTPUT")"
clang $FLAGS -fobjc-arc -O2 -Wall -Wextra -Werror \
    "$ROOT"/core/*.m -framework Foundation -framework IOKit \
    -framework ColorSync -framework CoreGraphics -o "$OUTPUT"
codesign -f -s - "$OUTPUT"
printf 'built %s\n' "$OUTPUT"

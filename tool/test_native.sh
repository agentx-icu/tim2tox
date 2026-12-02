#!/usr/bin/env bash
# Configure arguments may select a dependency prefix, toolchain or generator.
set -euo pipefail

cd "$(dirname "$0")/.."
cmake "$@" -S . -B build-tests -DCMAKE_BUILD_TYPE=Release -DBUILD_FFI=ON -DTIM2TOX_BUILD_TESTS=ON
cmake --build build-tests --config Release --parallel

cd build-tests/test
# CTest 3.16 has no --no-tests=error. Check for an enabled test before running.
if ! LC_ALL=C ctest -C Release -N | awk '
    /^[[:space:]]*Test +#[0-9]+: / && !/ \(Disabled\)$/ { found = 1 }
    END { exit !found }
'; then
    echo "CTest could not enumerate an enabled native test." >&2
    exit 1
fi
ctest -C Release --output-on-failure

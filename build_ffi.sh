#!/bin/bash
# Build the FFI library used by the local Flutter tests.

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"

# Cross-platform native library extension/prefix
case "$OSTYPE" in
  darwin*) LIB_EXT="dylib"; LIB_PREFIX="lib" ;;
  linux*)  LIB_EXT="so"; LIB_PREFIX="lib" ;;
  msys*|cygwin*|mingw*) LIB_EXT="dll"; LIB_PREFIX="" ;;
  *) LIB_EXT="dylib"; LIB_PREFIX="lib" ;;
esac
LIB_NAME="${LIB_PREFIX}tim2tox_ffi.${LIB_EXT}"

# This is the library auto_tests/ runs against, so the test-only FFI hooks
# (tim2tox_ffi_mm6_send_crafted_challenge) are compiled in here. They are OFF in
# CMake by default and every app/CI build configures its own build tree without
# them; export TIM2TOX_ENABLE_TEST_HOOKS=OFF to get a hook-free library from
# this script too.
TEST_HOOKS="${TIM2TOX_ENABLE_TEST_HOOKS:-ON}"

# Colors for output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Ensure build directory exists
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# Set up PKG_CONFIG_PATH and CMAKE_PREFIX_PATH to help CMake find dependencies
# Check if Homebrew is installed and set paths accordingly
if command -v brew >/dev/null 2>&1; then
    BREW_PREFIX=$(brew --prefix)
    export PKG_CONFIG_PATH="${BREW_PREFIX}/opt/opus/lib/pkgconfig:${BREW_PREFIX}/opt/libvpx/lib/pkgconfig:${BREW_PREFIX}/opt/libconfig/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
    export CMAKE_PREFIX_PATH="${BREW_PREFIX}/opt/opus:${BREW_PREFIX}/opt/libvpx:${BREW_PREFIX}/opt/libconfig:${CMAKE_PREFIX_PATH:-}"
fi

# Configure CMake if needed
# Check if required options are enabled in cache, if not, reconfigure
if [[ ! -f "CMakeCache.txt" ]] || ! grep -q '^BUILD_FFI:BOOL=ON$' CMakeCache.txt || \
   ! grep -q "BUILD_TOXAV:BOOL=ON" "CMakeCache.txt" 2>/dev/null || \
   ! grep -q "MUST_BUILD_TOXAV:BOOL=ON" "CMakeCache.txt" 2>/dev/null || \
   ! grep -q "DHT_BOOTSTRAP:BOOL=ON" "CMakeCache.txt" 2>/dev/null || \
   ! grep -q "BOOTSTRAP_DAEMON:BOOL=ON" "CMakeCache.txt" 2>/dev/null || \
   ! grep -q "TIM2TOX_ENABLE_TEST_HOOKS:BOOL=$TEST_HOOKS" "CMakeCache.txt" 2>/dev/null; then
    if [[ ! -f "CMakeCache.txt" ]]; then
        echo -e "${BLUE}Configuring CMake...${NC}"
    else
        echo -e "${YELLOW}Required build options not enabled in cache, reconfiguring...${NC}"
    fi
    cmake .. \
        -DCMAKE_BUILD_TYPE=Release \
        -DSTRICT_ABI=OFF \
        -DBOOTSTRAP_DAEMON=ON \
        -DBUILD_TOXAV=ON \
        -DMUST_BUILD_TOXAV=ON \
        -DDHT_BOOTSTRAP=ON \
        -DENABLE_SHARED=OFF \
        -DENABLE_STATIC=ON \
        -DUNITTEST=OFF \
        -DAUTOTEST=OFF \
        -DBUILD_MISC_TESTS=OFF \
        -DBUILD_FUN_UTILS=OFF \
        -DBUILD_FUZZ_TESTS=OFF \
        -DUSE_IPV6=ON \
        -DEXPERIMENTAL_API=OFF \
        -DERROR=ON \
        -DWARNING=ON \
        -DINFO=ON \
        -DTRACE=OFF \
        -DDEBUG=OFF \
        -DBUILD_FFI=ON \
        -DTIM2TOX_ENABLE_TEST_HOOKS="$TEST_HOOKS"
fi

# Let the selected generator check target dependencies and avoid rebuilding unchanged files.
jobs="${CMAKE_BUILD_PARALLEL_LEVEL:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
cmake --build . --config Release --target tim2tox_ffi --parallel "$jobs"

if grep -q '^CMAKE_CONFIGURATION_TYPES:' CMakeCache.txt; then
    LIB_FILE="ffi/Release/$LIB_NAME"
else
    LIB_FILE="ffi/$LIB_NAME"
fi
if [[ ! -f "$LIB_FILE" ]]; then
    echo "FFI library missing after build: $LIB_FILE" >&2
    exit 1
fi
echo -e "${GREEN}Built $LIB_FILE${NC}"

case "$OSTYPE" in
    darwin*) nm_flags=(-gU) ;;
    linux*)  nm_flags=(-D --defined-only) ;;
    *)       nm_flags=(-g --defined-only) ;;
esac
if nm "${nm_flags[@]}" "$LIB_FILE" 2>/dev/null | grep -Eq '[[:space:]]_?Dart_PostCObject_DL$'; then
    echo -e "${GREEN}Verified Dart_PostCObject_DL${NC}"
else
    echo -e "${YELLOW}Warning: Dart_PostCObject_DL was not found${NC}"
fi

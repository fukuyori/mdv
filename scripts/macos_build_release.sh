#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-"$ROOT_DIR/build-release"}"
CONFIG="${CONFIG:-Release}"
IFS= read -r DEFAULT_QT_VERSION < "$ROOT_DIR/qt-default-version.txt"
[[ "$DEFAULT_QT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  echo "error: invalid qt-default-version.txt: $DEFAULT_QT_VERSION" >&2
  exit 1
}

# shellcheck source-path=SCRIPTDIR
# shellcheck source=qt-discovery.sh
source "$ROOT_DIR/scripts/qt-discovery.sh"
qt_search_roots=()
if [[ -n "${HOME:-}" ]]; then
  qt_search_roots+=( "$HOME/Qt" )
fi
qt_search_roots+=( "/opt/Qt" "/usr/local/Qt" )
mdv_select_qt "$ROOT_DIR" "$DEFAULT_QT_VERSION" "macos" "${qt_search_roots[@]}"

CMAKE_BIN="${CMAKE_BIN:-"$QT_ROOT/bin/qt-cmake"}"

cmake_args=(
  -S "$ROOT_DIR"
  -B "$BUILD_DIR"
  -DCMAKE_BUILD_TYPE="$CONFIG"
  -DCMAKE_DISABLE_FIND_PACKAGE_WrapVulkanHeaders=ON
  -U 'Qt6*_DIR'
)
if [[ -n "${QT_ROOT:-}" ]]; then
  cmake_args+=(
    -DCMAKE_PREFIX_PATH="$QT_ROOT"
    -DQt6_DIR="$QT_ROOT/lib/cmake/Qt6"
  )
fi

if [[ "$(uname -s)" == "Darwin" ]]; then
  MACOS_SDK_ROOT="$(xcrun --sdk macosx --show-sdk-path)"
  cmake_args+=(
    -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-26.0}"
    -DCMAKE_OSX_SYSROOT="$MACOS_SDK_ROOT"
  )
fi

echo "Using Qt from $QT_ROOT"
"$CMAKE_BIN" "${cmake_args[@]}"
cmake --build "$BUILD_DIR" --config "$CONFIG" --parallel

if [[ "$(uname -s)" == "Darwin" ]]; then
  echo "Built: $BUILD_DIR/mdv.app"
else
  echo "Built: $BUILD_DIR/mdv"
fi

#!/usr/bin/env bash
#
# Build a release binary of mdv on Linux.
#
# Environment overrides:
#   BUILD_DIR   Output build directory (default: <repo>/build-release)
#   CONFIG      CMake build type       (default: Release)
#   CMAKE_BIN   cmake executable       (default: selected Qt's bin/qt-cmake)
#   QT_ROOT     Qt 6.10.3+ prefix (default: Qt 6.11.3 under ~/Qt or /opt/Qt)
#   JOBS        Parallel build jobs    (default: all available cores)
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-"$ROOT_DIR/build-release"}"
CONFIG="${CONFIG:-Release}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
IFS= read -r DEFAULT_QT_VERSION < "$ROOT_DIR/qt-default-version.txt"
[[ "$DEFAULT_QT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  echo "error: invalid qt-default-version.txt: $DEFAULT_QT_VERSION" >&2
  exit 1
}

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "error: this script is for Linux (detected $(uname -s))." >&2
  echo "       use scripts/macos_build_release.sh on macOS." >&2
  exit 1
fi

# shellcheck source-path=SCRIPTDIR
# shellcheck source=qt-discovery.sh
source "$ROOT_DIR/scripts/qt-discovery.sh"
qt_search_roots=()
if [[ -n "${HOME:-}" ]]; then
  qt_search_roots+=( "$HOME/Qt" )
fi
qt_search_roots+=( "/opt/Qt" "/usr/local/Qt" )
mdv_select_qt "$ROOT_DIR" "$DEFAULT_QT_VERSION" "gcc_64" "${qt_search_roots[@]}"

CMAKE_BIN="${CMAKE_BIN:-"$QT_ROOT/bin/qt-cmake"}"

cmake_args=(
  -S "$ROOT_DIR"
  -B "$BUILD_DIR"
  -DCMAKE_BUILD_TYPE="$CONFIG"
)
if [[ -n "${QT_ROOT:-}" ]]; then
  cmake_args+=( -DCMAKE_PREFIX_PATH="$QT_ROOT" )
fi

echo "==> Configuring ($CONFIG) with $CMAKE_BIN"
echo "==> Using Qt from $QT_ROOT"
"$CMAKE_BIN" "${cmake_args[@]}"

echo "==> Building with $JOBS job(s)"
cmake --build "$BUILD_DIR" --config "$CONFIG" --parallel "$JOBS"

echo "Built: $BUILD_DIR/mdv"

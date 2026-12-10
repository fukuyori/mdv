#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../scripts/qt-discovery.sh
source "$ROOT_DIR/scripts/qt-discovery.sh"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

make_kit() {
  mkdir -p "$1/bin"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$1/bin/qt-cmake"
  chmod +x "$1/bin/qt-cmake"
}

expect_qt() {
  local expected="$1" kit="$2"
  mdv_select_qt "$ROOT_DIR" 6.11.3 "$kit" "$test_root/first" "$test_root/second"
  [[ "$QT_ROOT" == "$expected" ]] || {
    echo "FAIL: expected $expected, got $QT_ROOT" >&2
    exit 1
  }
  unset QT_ROOT
}

for kit in gcc_64 macos; do
  unset QT_ROOT
  make_kit "$test_root/first/6.9.9/$kit"
  make_kit "$test_root/first/6.10.3/$kit"
  make_kit "$test_root/first/6.11.2/$kit"
  make_kit "$test_root/second/6.12.0/$kit"
  make_kit "$test_root/first/6.99.0-beta/$kit"
  mkdir -p "$test_root/first/6.99.0/$kit/bin"
  expect_qt "$test_root/second/6.12.0/$kit" "$kit"
  make_kit "$test_root/first/6.12.0/$kit"
  expect_qt "$test_root/first/6.12.0/$kit" "$kit"
  make_kit "$test_root/second/6.11.3/$kit"
  expect_qt "$test_root/second/6.11.3/$kit" "$kit"
  QT_ROOT="$test_root/first/6.10.3/$kit"
  expect_qt "$QT_ROOT" "$kit"
  QT_ROOT="$test_root/missing"
  if mdv_select_qt "$ROOT_DIR" 6.11.3 "$kit" "$test_root/first"; then
    echo 'FAIL: invalid explicit QT_ROOT accepted' >&2
    exit 1
  fi
  unset QT_ROOT
  if mdv_select_qt "$ROOT_DIR" 6.11.3 "$kit" "$test_root/empty"; then
    echo 'FAIL: missing Qt accepted' >&2
    exit 1
  fi
  make_kit "$test_root/old/6.10.2/$kit"
  if mdv_select_qt "$ROOT_DIR" 6.11.3 "$kit" "$test_root/old"; then
    echo 'FAIL: unsupported Qt accepted' >&2
    exit 1
  fi
  echo "PASS: $kit discovery, priorities, version ordering and failures"
done

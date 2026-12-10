#!/usr/bin/env bash
# Shared by Linux and macOS release builds; compatible with macOS Bash 3.2.

mdv_qt_version_at_least() {
  local a b c x y z
  IFS=. read -r a b c <<< "$1"
  IFS=. read -r x y z <<< "$2"
  (( 10#$a > 10#$x ||
     (10#$a == 10#$x && 10#$b > 10#$y) ||
     (10#$a == 10#$x && 10#$b == 10#$y && 10#$c >= 10#$z) ))
}

mdv_select_qt() {
  local repo_root="$1" default_version="$2" kit="$3"
  shift 3
  local root candidate version minimum best_version="" best_prefix=""

  if [[ -n "${QT_ROOT:-}" ]]; then
    if [[ ! -x "$QT_ROOT/bin/qt-cmake" ]]; then
      echo "error: QT_ROOT does not contain bin/qt-cmake: $QT_ROOT" >&2
      return 1
    fi
    return 0
  fi

  for root in "$@"; do
    candidate="$root/$default_version/$kit"
    if [[ -x "$candidate/bin/qt-cmake" ]]; then
      QT_ROOT="$candidate"
      return 0
    fi
  done

  minimum="$(sed -n 's/^set(MDV_MIN_QT_VERSION \([0-9.]*\)).*/\1/p' "$repo_root/CMakeLists.txt" | tr -d '\r')"
  if [[ ! "$minimum" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: could not read MDV_MIN_QT_VERSION from CMakeLists.txt." >&2
    return 1
  fi

  for root in "$@"; do
    for candidate in "$root"/6.*; do
      version="${candidate##*/}"
      [[ "$version" =~ ^6\.[0-9]+\.[0-9]+$ ]] || continue
      [[ -x "$candidate/$kit/bin/qt-cmake" ]] || continue
      mdv_qt_version_at_least "$version" "$minimum" || continue
      if [[ -z "$best_version" ]] ||
         { [[ "$version" != "$best_version" ]] && mdv_qt_version_at_least "$version" "$best_version"; }; then
        best_version="$version"
        best_prefix="$candidate/$kit"
      fi
    done
  done

  if [[ -z "$best_prefix" ]]; then
    echo "error: no usable Qt 6 $kit kit (minimum $minimum) was found." >&2
    echo "       install Qt $default_version under ~/Qt or /opt/Qt, or set QT_ROOT explicitly." >&2
    return 1
  fi
  QT_ROOT="$best_prefix"
  echo "warning: default Qt $default_version was not found. Using Qt $best_version: $QT_ROOT" >&2
}

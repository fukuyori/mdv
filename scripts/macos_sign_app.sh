#!/usr/bin/env bash
set -euo pipefail

# Deploys the Qt runtime into the Release app bundle and signs it with the
# Developer ID Application identity, leaving the result in $DIST_DIR/stage.
# macos_sign_dmg_notarize.sh and macos_package_pkg.sh both consume that stage,
# so the app is built and signed exactly once regardless of which artifacts are
# produced from it.

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This script only runs on macOS." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-"$ROOT_DIR/build-release"}"
DIST_DIR="${DIST_DIR:-"$ROOT_DIR/dist/macos"}"
APP_NAME="${APP_NAME:-mdv}"
ENTITLEMENTS="${ENTITLEMENTS:-"$ROOT_DIR/scripts/macos/entitlements.plist"}"
APP_SOURCE="$BUILD_DIR/$APP_NAME.app"

# This script recursively replaces its output directory. Resolve symlinks and
# refuse any override outside the repository's dedicated dist tree.
mkdir -p "$ROOT_DIR/dist" "$DIST_DIR"
SAFE_DIST_ROOT="$(cd "$ROOT_DIR/dist" && pwd -P)"
DIST_DIR="$(cd "$DIST_DIR" && pwd -P)"
case "$DIST_DIR/" in
  "$SAFE_DIST_ROOT/"*) ;;
  *) echo "DIST_DIR must be inside $SAFE_DIST_ROOT: $DIST_DIR" >&2; exit 1 ;;
esac

STAGE_DIR="$DIST_DIR/stage"
APP_PATH="$STAGE_DIR/$APP_NAME.app"

detect_identity() {
  security find-identity -v -p codesigning \
    | awk -F '"' '/Developer ID Application/ { print $2; exit }'
}

CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-"$(detect_identity)"}"
if [[ -z "$CODESIGN_IDENTITY" ]]; then
  echo "Developer ID Application identity not found." >&2
  echo "Set CODESIGN_IDENTITY=\"Developer ID Application: ...\" and retry." >&2
  exit 1
fi

if [[ ! -d "$APP_SOURCE" ]]; then
  echo "App bundle not found: $APP_SOURCE" >&2
  echo "Run scripts/macos_build_release.sh first." >&2
  exit 1
fi

# Deploy from the same Qt the app was built against. Using whatever
# macdeployqt/qtpaths happens to be first on PATH (e.g. Homebrew's) mixes Qt
# patch releases inside the bundle, and Qt plugins refuse to load against a
# QtGui from a different patch release ("Could not load the Qt platform plugin
# "cocoa" even though it was found").
resolve_qt_root() {
  local qt6_dir
  qt6_dir="$(sed -n 's/^Qt6_DIR:[A-Z]*=//p' "$BUILD_DIR/CMakeCache.txt" 2>/dev/null | head -n 1)"
  if [[ -n "$qt6_dir" && -d "$qt6_dir" ]]; then
    (cd "$qt6_dir/../../.." && pwd -P)
    return
  fi

  local default_version qt_candidate
  IFS= read -r default_version < "$ROOT_DIR/qt-default-version.txt"
  for qt_candidate in \
    "${HOME:+$HOME/Qt/$default_version/macos}" \
    "/opt/Qt/$default_version/macos" \
    "/usr/local/Qt/$default_version/macos"; do
    if [[ -n "$qt_candidate" && -x "$qt_candidate/bin/macdeployqt" ]]; then
      echo "$qt_candidate"
      return
    fi
  done
}

QT_ROOT="${QT_ROOT:-"$(resolve_qt_root)"}"
MACDEPLOYQT="$QT_ROOT/bin/macdeployqt"
QT_PLUGIN_ROOT="$QT_ROOT/plugins"
if [[ -z "$QT_ROOT" || ! -x "$MACDEPLOYQT" || ! -d "$QT_PLUGIN_ROOT" ]]; then
  echo "Qt used for the build was not found (QT_ROOT=${QT_ROOT:-<unset>})." >&2
  echo "Set QT_ROOT to the Qt prefix (e.g. ~/Qt/6.11.3/macos) and retry." >&2
  exit 1
fi
echo "Deploying Qt from $QT_ROOT"

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"
cp -R "$APP_SOURCE" "$APP_PATH"
find "$APP_PATH" -name "_CodeSignature" -type d -prune -exec rm -rf {} +

"$MACDEPLOYQT" "$APP_PATH" -verbose=1 -no-plugins -no-codesign
find "$APP_PATH" -name "_CodeSignature" -type d -prune -exec rm -rf {} +

# Prints the QtCore version a Mach-O file was linked against (or, for QtCore
# itself, its own version).
qtcore_version_of() {
  otool -L "$1" | awk '/QtCore\.framework\/Versions\/A\/QtCore .*current version/{ v = $NF; sub(/\)$/, "", v); print v; exit }'
}

copy_required_plugin() {
  local relative_path="$1"
  local source="$QT_PLUGIN_ROOT/$relative_path"
  local destination="$APP_PATH/Contents/PlugIns/$relative_path"

  if [[ ! -f "$source" ]]; then
    echo "Required Qt plugin not found: $source" >&2
    exit 1
  fi

  mkdir -p "$(dirname "$destination")"
  cp "$source" "$destination"
  install_name_tool -add_rpath "@loader_path/../../Frameworks" "$destination" >/dev/null 2>&1 || true
}

deploy_required_qt_plugins() {
  copy_required_plugin "platforms/libqcocoa.dylib"
  copy_required_plugin "styles/libqmacstyle.dylib"
  copy_required_plugin "imageformats/libqgif.dylib"
  copy_required_plugin "imageformats/libqicns.dylib"
  copy_required_plugin "imageformats/libqico.dylib"
  copy_required_plugin "imageformats/libqjpeg.dylib"
  copy_required_plugin "imageformats/libqwebp.dylib"
}

verify_plugin_qt_versions() {
  local qtcore="$FRAMEWORKS_DIR/QtCore.framework/Versions/A/QtCore"
  local expected plugin actual
  expected="$(qtcore_version_of "$qtcore")"
  if [[ -z "$expected" ]]; then
    echo "Could not determine the bundled QtCore version: $qtcore" >&2
    exit 1
  fi
  while IFS= read -r plugin; do
    actual="$(qtcore_version_of "$plugin")"
    if [[ "$actual" != "$expected" ]]; then
      echo "Qt version mismatch: $plugin links QtCore ${actual:-?}, bundle has $expected" >&2
      exit 1
    fi
  done < <(find "$APP_PATH/Contents/PlugIns" -name "*.dylib" -type f -print)
}

# macdeployqt (against Homebrew's modular Qt) leaves absolute /opt/homebrew
# load commands in QtWebEngineProcess and in the plugins we copy ourselves,
# and rewrites the rest to @executable_path/../Frameworks. Under the hardened
# runtime dyld rejects the Homebrew libraries (different Team ID), and the
# @executable_path form only resolves from the main executable, not from the
# QtWebEngineProcess helper — either way the renderer process dies and the
# preview pane stays blank. Rewrite every such reference to @rpath and bundle
# any non-Qt dylibs they depend on.
FRAMEWORKS_DIR="$APP_PATH/Contents/Frameworks"
EXEC_PREFIX="@executable_path/../Frameworks/"

homebrew_refs() {
  otool -L "$1" | awk '/\/opt\/homebrew\/|@executable_path\/\.\.\/Frameworks\//{ print $1 }'
}

rpath_name_for() {
  local ref="$1"
  if [[ "$ref" == "$EXEC_PREFIX"* ]]; then
    echo "@rpath/${ref#"$EXEC_PREFIX"}"
  elif [[ "$ref" == *".framework/"* ]]; then
    echo "@rpath/${ref#*/lib/}"
  else
    echo "@rpath/$(basename "$ref")"
  fi
}

fix_homebrew_references() {
  local pending=()
  local file ref new_ref own_id bundled
  while IFS= read -r file; do
    if is_macho "$file"; then
      pending+=("$file")
    fi
  done < <(find "$APP_PATH/Contents" -type f -print)

  while ((${#pending[@]} > 0)); do
    file="${pending[0]}"
    pending=("${pending[@]:1}")
    own_id="$(otool -D "$file" 2>/dev/null | sed -n '2p')"
    while IFS= read -r ref; do
      [[ -n "$ref" ]] || continue
      new_ref="$(rpath_name_for "$ref")"
      if [[ "$ref" == "$EXEC_PREFIX"* || "$ref" == *".framework/"* ]]; then
        local bundled_name="${new_ref#@rpath/}"
        if [[ ! -e "$FRAMEWORKS_DIR/$bundled_name" ]]; then
          echo "Library referenced by $file is not bundled: $bundled_name" >&2
          exit 1
        fi
      else
        bundled="$FRAMEWORKS_DIR/$(basename "$ref")"
        if [[ ! -f "$bundled" ]]; then
          if [[ ! -e "$ref" ]]; then
            echo "Missing dylib referenced by $file: $ref" >&2
            exit 1
          fi
          cp "$ref" "$bundled"
          chmod 644 "$bundled"
          install_name_tool -id "$new_ref" "$bundled"
          pending+=("$bundled")
        fi
      fi
      if [[ "$ref" == "$own_id" ]]; then
        install_name_tool -id "$new_ref" "$file"
      else
        install_name_tool -change "$ref" "$new_ref" "$file"
      fi
    done < <(homebrew_refs "$file")
  done
}

normalize_rpaths() {
  local main_exe="$APP_PATH/Contents/MacOS/$APP_NAME"
  local file rpath
  while IFS= read -r file; do
    is_macho "$file" || continue
    while IFS= read -r rpath; do
      install_name_tool -delete_rpath "$rpath" "$file"
    done < <(otool -l "$file" | awk '/LC_RPATH/{ getline; getline; if ($2 ~ /^\/opt\/homebrew\//) print $2 }')
  done < <(find "$APP_PATH/Contents" -type f -print)

  if ! otool -l "$main_exe" | grep -q "@executable_path/\.\./Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$main_exe"
  fi
}

verify_no_homebrew_references() {
  local file leftover
  while IFS= read -r file; do
    is_macho "$file" || continue
    leftover="$(homebrew_refs "$file")"
    if [[ -n "$leftover" ]]; then
      echo "Unresolved /opt/homebrew or @executable_path references remain in $file:" >&2
      echo "$leftover" >&2
      exit 1
    fi
  done < <(find "$APP_PATH/Contents" -type f -print)
}

sign_path() {
  local path="$1"
  codesign --force --timestamp --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --sign "$CODESIGN_IDENTITY" "$path"
}

remove_signature_if_present() {
  local path="$1"
  codesign --remove-signature "$path" >/dev/null 2>&1 || true
}

is_macho() {
  file "$1" | grep -q "Mach-O"
}

sign_macho_files() {
  while IFS= read -r path; do
    if is_macho "$path"; then
      remove_signature_if_present "$path"
      sign_path "$path"
    fi
  done < <(find "$APP_PATH/Contents" -type f -print | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)
}

sign_bundle_dirs() {
  while IFS= read -r path; do
    remove_signature_if_present "$path"
    sign_path "$path"
  done < <(find "$APP_PATH/Contents" \( -name "*.framework" -o -name "*.app" \) -type d -print | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)
}

deploy_required_qt_plugins
verify_plugin_qt_versions
fix_homebrew_references
normalize_rpaths
verify_no_homebrew_references
sign_macho_files
sign_bundle_dirs

sign_path "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
spctl --assess --type execute --verbose=2 "$APP_PATH" || true

echo "Deployed and signed: $APP_PATH"

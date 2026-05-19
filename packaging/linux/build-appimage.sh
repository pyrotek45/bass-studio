#!/usr/bin/env bash
# Build a portable AppImage from the CMake dist/ bundle (same layout as dist-installer).
#
# Prerequisites:
#   - A RelWithDebInfo (or Release) build with dist-installer completed, OR pass --build
#   - appimagetool OR (linuxdeploy + linuxdeploy-plugin-appimage)
#
# Usage:
#   ./packaging/linux/build-appimage.sh
#   ./packaging/linux/build-appimage.sh --build
#   BUILD_DIR=build OUTPUT_DIR=build/appimage ./packaging/linux/build-appimage.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_ROOT/build}"
DIST_DIR="${DIST_DIR:-$BUILD_DIR/dist}"
APPDIR="${APPDIR:-$BUILD_DIR/AppDir}"
OUTPUT_DIR="${OUTPUT_DIR:-$BUILD_DIR/appimage}"
DESKTOP_FILE="$SCRIPT_DIR/bass-studio.desktop"
ICON_FILE="${ICON_FILE:-$PROJECT_ROOT/res/icons/daw_icon.png}"
BINARY_NAME="${BINARY_NAME:-bass}"
DO_BUILD=0

usage() {
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --build) DO_BUILD=1; shift ;;
        -h|--help) usage 0 ;;
        *) echo "Unknown option: $1" >&2; usage 1 ;;
    esac
done

if [[ ! -f "$DIST_DIR/$BINARY_NAME" ]]; then
    if [[ "$DO_BUILD" -eq 1 ]]; then
        echo "==> Running dist-installer in $BUILD_DIR"
        cmake --build "$BUILD_DIR" --target dist-installer
    else
        echo "error: $DIST_DIR/$BINARY_NAME not found." >&2
        echo "Build first: cmake --build build --target dist-installer" >&2
        echo "Or re-run with --build" >&2
        exit 1
    fi
fi

if [[ ! -f "$ICON_FILE" ]]; then
    echo "error: icon not found at $ICON_FILE" >&2
    exit 1
fi

VERSION="$(
    git -C "$PROJECT_ROOT" describe --tags --always --dirty 2>/dev/null \
        || echo "dev"
)"
VERSION="${VERSION#v}"
APPIMAGE_NAME="BassStudio-${VERSION}-x86_64.AppImage"

rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib"

echo "==> Populating AppDir from $DIST_DIR"
# Flat dist layout: bass, daw-pluginscanner, lib/, res/, defaults/, docs/
cp -a "$DIST_DIR"/. "$APPDIR/usr/"

# Desktop + icon at AppDir root (AppImage convention)
cp "$DESKTOP_FILE" "$APPDIR/bass-studio.desktop"
cp "$ICON_FILE" "$APPDIR/bass-studio.png"
ln -sf bass-studio.png "$APPDIR/.DirIcon"

cat > "$APPDIR/AppRun" <<'APPRUN'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")")"
export LD_LIBRARY_PATH="$HERE/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export SUIL_MODULE_DIR="${SUIL_MODULE_DIR:-$HERE/usr/lib/suil-0}"
cd "$HERE/usr"
exec "$HERE/usr/bass" "$@"
APPRUN
chmod +x "$APPDIR/AppRun"

mkdir -p "$OUTPUT_DIR"

appimagetool="$(command -v appimagetool || true)"

if [[ -n "$appimagetool" ]]; then
    echo "==> Packaging with appimagetool"
    # Libraries are already in usr/lib with \$ORIGIN/lib from dist-installer.
    ARCH=x86_64 VERSION="$VERSION" \
        "$appimagetool" "$APPDIR" "$OUTPUT_DIR/$APPIMAGE_NAME"
else
    linuxdeploy="${LINUXDEPLOY:-$(command -v linuxdeploy || true)}"
    linuxdeploy_plugin="${LINUXDEPLOY_PLUGIN_APPIMAGE:-$(command -v linuxdeploy-plugin-appimage || true)}"
    if [[ -n "$linuxdeploy" && -n "$linuxdeploy_plugin" ]]; then
        echo "==> Packaging with linuxdeploy"
        export ARCH=x86_64 VERSION
        "$linuxdeploy" \
            --appdir "$APPDIR" \
            --executable "$APPDIR/usr/$BINARY_NAME" \
            --desktop-file "$APPDIR/bass-studio.desktop" \
            --icon-file "$APPDIR/bass-studio.png" \
            --output appimage
        found="$(find "$BUILD_DIR" -maxdepth 1 -name '*.AppImage' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)"
        if [[ -n "$found" ]]; then
            mv -f "$found" "$OUTPUT_DIR/$APPIMAGE_NAME"
        fi
    else
        echo "error: install appimagetool (recommended) or linuxdeploy + linuxdeploy-plugin-appimage" >&2
        echo "  nix-shell -p appimagekit" >&2
        exit 1
    fi
fi

if [[ ! -f "$OUTPUT_DIR/$APPIMAGE_NAME" ]]; then
    # appimagetool may use desktop file name
    alt="$(find "$OUTPUT_DIR" -maxdepth 1 -name '*.AppImage' | head -1)"
    if [[ -n "$alt" ]]; then
        mv -f "$alt" "$OUTPUT_DIR/$APPIMAGE_NAME"
    fi
fi

if [[ -f "$OUTPUT_DIR/$APPIMAGE_NAME" ]]; then
    chmod +x "$OUTPUT_DIR/$APPIMAGE_NAME"
    echo "==> Wrote $OUTPUT_DIR/$APPIMAGE_NAME"
else
    echo "error: AppImage was not created" >&2
    exit 1
fi

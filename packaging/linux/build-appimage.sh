#!/usr/bin/env bash
# Build a self-contained Bass Studio AppImage (x86_64 or aarch64).
#
# Requires a Clang Linux build and CMake target dist-bundle-linux (or --build).
# Uses linuxdeploy (+ gtk + appimage plugins) when available; downloads them if missing.
#
# Usage:
#   ./packaging/linux/build-appimage.sh
#   ./packaging/linux/build-appimage.sh --build
#   cmake --build build --target dist-appimage
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_ROOT/build}"
DIST_DIR="${DIST_DIR:-$BUILD_DIR/dist}"
# Do not use the shell variable name APPDIR: AppImage runtimes export it and break paths.
BASS_APPDIR="${BASS_APPDIR:-$BUILD_DIR/AppDir}"
OUTPUT_DIR="${OUTPUT_DIR:-$BUILD_DIR/appimage}"
TOOLS_DIR="${TOOLS_DIR:-$BUILD_DIR/tools}"
DESKTOP_FILE="$SCRIPT_DIR/bass-studio.desktop"
ICON_FILE="${ICON_FILE:-$PROJECT_ROOT/res/icons/daw_icon.png}"
BINARY_NAME="${BINARY_NAME:-bass}"
SCANNER_NAME="${SCANNER_NAME:-daw-pluginscanner}"
DO_BUILD=0
USER_ARCH=""

LINUXDEPLOY_VERSION="${LINUXDEPLOY_VERSION:-continuous}"
LINUXDEPLOY_BASE="https://github.com/linuxdeploy"

usage() {
    sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

log() { echo "==> $*" >&2; }

need_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "error: required command '$1' not found" >&2
        return 1
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --build) DO_BUILD=1; shift ;;
        --arch)
            USER_ARCH="$2"
            shift 2
            ;;
        -h|--help) usage 0 ;;
        *) echo "Unknown option: $1" >&2; usage 1 ;;
    esac
done

# shellcheck source=arch.sh
source "$SCRIPT_DIR/arch.sh"
if [[ -n "$USER_ARCH" ]]; then
    LINUX_ARCH="$USER_ARCH"
    export LINUX_ARCH
fi
linux_arch_init
log "AppImage architecture: ${LINUX_ARCH}"

need_cmd cmake
need_cmd curl
need_cmd file

mkdir -p "$TOOLS_DIR" "$OUTPUT_DIR"

fetch_appimage() {
    local name="$1" url="$2"
    local dest="$TOOLS_DIR/$name"
    if [[ -x "$dest" ]]; then
        printf '%s' "$dest"
        return 0
    fi
    log "Downloading $name"
    if ! curl -fsSL -o "$dest" "$url"; then
        rm -f "$dest"
        return 1
    fi
    chmod +x "$dest"
    printf '%s' "$dest"
}

ensure_linuxdeploy_tools() {
    LINUXDEPLOY="$(fetch_appimage "linuxdeploy-${ARCH}.AppImage" \
        "${LINUXDEPLOY_BASE}/linuxdeploy/releases/download/${LINUXDEPLOY_VERSION}/linuxdeploy-${ARCH}.AppImage")"
    LINUXDEPLOY_PLUGIN_APPIMAGE="$(fetch_appimage "linuxdeploy-plugin-appimage-${ARCH}.AppImage" \
        "${LINUXDEPLOY_BASE}/linuxdeploy-plugin-appimage/releases/download/${LINUXDEPLOY_VERSION}/linuxdeploy-plugin-appimage-${ARCH}.AppImage")"
    export LINUXDEPLOY LINUXDEPLOY_PLUGIN_APPIMAGE
    # Gtk plugin repo is optional; linuxdeploy still bundles direct ELF deps without it.
    LINUXDEPLOY_PLUGIN_GTK=""
    if gtk_path="$(fetch_appimage "linuxdeploy-plugin-gtk-${ARCH}.AppImage" \
        "${LINUXDEPLOY_BASE}/linuxdeploy-plugin-gtk/releases/download/${LINUXDEPLOY_VERSION}/linuxdeploy-plugin-gtk-${ARCH}.AppImage" \
        2>/dev/null)"; then
        LINUXDEPLOY_PLUGIN_GTK="$gtk_path"
    else
        log "linuxdeploy-plugin-gtk not available; bundling ELF dependencies only"
    fi
    export LINUXDEPLOY_PLUGIN_GTK
}

run_appimage_tool() {
    # FUSE may be unavailable in CI/containers; extract-and-run always works.
    # Clear APPDIR* left by a previously extracted AppImage (linuxdeploy would use them).
    env -u APPDIR -u APPDIR_EXECUTABLE -u APPIMAGE -u ARGV0 \
        APPIMAGE_EXTRACT_AND_RUN=1 "$@"
}

bundle_python_if_needed() {
    local bin="$1" dest="$BASS_APPDIR/usr/lib"
    if ! ldd "$bin" 2>/dev/null | grep -q 'libpython'; then
        return 0
    fi
    local pylib=""
    if command -v python3 >/dev/null 2>&1; then
        pylib="$(python3 - <<'PY'
import pathlib, sys
major, minor = sys.version_info[:2]
for name in (f"libpython{major}.{minor}.so.1.0", f"libpython{major}.{minor}m.so.1.0"):
    p = pathlib.Path(sys.base_prefix) / "lib" / name
    if p.is_file():
        print(p)
        break
PY
)"
    fi
    if [[ -z "$pylib" || ! -f "$pylib" ]]; then
        log "warning: bass links libpython but python3 lib was not found; AppImage may not run on other systems"
        return 0
    fi
    local base
    base="$(basename "$pylib")"
    if [[ -f "$dest/$base" ]]; then
        return 0
    fi
    log "Bundling $base"
    cp -L "$pylib" "$dest/$base"
    chmod u+w "$dest/$base"
}

ensure_dist() {
    if [[ "$DO_BUILD" -eq 1 ]] || [[ ! -f "$DIST_DIR/$BINARY_NAME" ]]; then
        log "Building dist-bundle-linux in $BUILD_DIR"
        cmake --build "$BUILD_DIR" --target dist-bundle-linux
    fi
    if [[ ! -f "$DIST_DIR/$BINARY_NAME" ]]; then
        echo "error: $DIST_DIR/$BINARY_NAME missing after dist-bundle-linux" >&2
        exit 1
    fi
    if [[ ! -d "$DIST_DIR/res" ]]; then
        echo "error: $DIST_DIR/res missing (dist-bundle-linux should copy res/)" >&2
        exit 1
    fi
    if [[ ! -f "$DIST_DIR/defaults/data.zip" ]]; then
        echo "error: $DIST_DIR/defaults/data.zip missing" >&2
        exit 1
    fi
    if command -v patchelf >/dev/null 2>&1; then
        local dist_arch
        dist_arch="$(appimage_arch_from_binary "$DIST_DIR/$BINARY_NAME")" || true
        if [[ -n "${dist_arch:-}" && "$dist_arch" != "$LINUX_ARCH" ]]; then
            echo "error: dist binary is ${dist_arch} but AppImage target is ${LINUX_ARCH}" >&2
            exit 1
        fi
    fi
}

appimage_arch_from_binary() {
    local bin="$1"
    local elf_arch=""
    if elf_arch="$(patchelf --print-arch "$bin" 2>/dev/null)"; then
        :
    elif command -v readelf >/dev/null 2>&1; then
        case "$(readelf -h "$bin" 2>/dev/null | awk '/Machine:/{print $2}')" in
            Advanced\ Micro\ Devices\ X86-64 | X86-64) elf_arch=x86_64 ;;
            AArch64) elf_arch=aarch64 ;;
        esac
    fi
    case "$elf_arch" in
        amd64 | x86-64 | x86_64) echo x86_64 ;;
        aarch64 | AARCH64 | arm64) echo aarch64 ;;
        *) echo "$elf_arch" ;;
    esac
}

stage_appdir() {
  rm -rf "$BASS_APPDIR"
  mkdir -p "$BASS_APPDIR/usr/bin" "$BASS_APPDIR/usr/lib" "$BASS_APPDIR/usr/res" "$BASS_APPDIR/usr/defaults"

  log "Staging AppDir from $DIST_DIR"
  install -m755 "$DIST_DIR/$BINARY_NAME" "$BASS_APPDIR/usr/bin/$BINARY_NAME"
  if [[ -f "$DIST_DIR/$SCANNER_NAME" ]]; then
      install -m755 "$DIST_DIR/$SCANNER_NAME" "$BASS_APPDIR/usr/bin/$SCANNER_NAME"
  fi

  if [[ -d "$DIST_DIR/lib" ]]; then
      cp -a "$DIST_DIR/lib"/. "$BASS_APPDIR/usr/lib/"
  fi
  cp -a "$DIST_DIR/res"/. "$BASS_APPDIR/usr/res/"
  cp -a "$DIST_DIR/defaults"/. "$BASS_APPDIR/usr/defaults/"
  if [[ -d "$DIST_DIR/docs" ]]; then
      mkdir -p "$BASS_APPDIR/usr/docs"
      cp -a "$DIST_DIR/docs"/. "$BASS_APPDIR/usr/docs/"
  fi

  # Suil LV2 UI bridges (optional; present when built with LV2).
  local suil_src="${SUIL_MODULE_DIR:-}"
  if [[ -z "$suil_src" ]] && command -v pkg-config >/dev/null 2>&1; then
      suil_src="$(pkg-config --variable=module_dir suil 2>/dev/null || true)"
  fi
  if [[ -n "$suil_src" && -d "$suil_src" ]]; then
      mkdir -p "$BASS_APPDIR/usr/lib/suil-0"
      cp -a "$suil_src"/. "$BASS_APPDIR/usr/lib/suil-0/"
  fi

  cp "$DESKTOP_FILE" "$BASS_APPDIR/bass-studio.desktop"
  cp "$ICON_FILE" "$BASS_APPDIR/bass-studio.png"
  ln -sf bass-studio.png "$BASS_APPDIR/.DirIcon"

  cat > "$BASS_APPDIR/AppRun" <<'APPRUN'
#!/bin/sh
APPDIR="$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")")"
export LD_LIBRARY_PATH="${APPDIR}/usr/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
export SUIL_MODULE_DIR="${SUIL_MODULE_DIR:-${APPDIR}/usr/lib/suil-0}"
cd "${APPDIR}/usr"
exec "${APPDIR}/usr/bin/bass" "$@"
APPRUN
  chmod +x "$BASS_APPDIR/AppRun"
  chmod +x "$BASS_APPDIR/usr/bin/"*
}

# Copy extra shared libraries visible to ldd (e.g. libpython) into usr/lib.
bundle_extra_ldd_libs() {
    local bin="$1"
    local dest="$BASS_APPDIR/usr/lib"
    need_cmd ldd
    need_cmd patchelf || true
    while IFS= read -r line; do
        local libpath="${line#*=> }"
        libpath="${libpath%% *}"
        if [[ -z "$libpath" || "$libpath" == "not" ]]; then
            continue
        fi
        if [[ ! -f "$libpath" ]]; then
            continue
        fi
        local base
        base="$(basename "$libpath")"
        if [[ ! -f "$dest/$base" ]]; then
            cp -L "$libpath" "$dest/$base"
        fi
    done < <(ldd "$bin" 2>/dev/null | grep '=>' || true)
}

bundle_with_linuxdeploy() {
    ensure_linuxdeploy_tools
    export LINUXDEPLOY_PLUGIN_GTK
    log "Bundling shared libraries with linuxdeploy"
    if command -v patchelf >/dev/null 2>&1; then
        patchelf --set-rpath '$ORIGIN/../lib' "$BASS_APPDIR/usr/bin/$BINARY_NAME"
        [[ -f "$BASS_APPDIR/usr/bin/$SCANNER_NAME" ]] && \
            patchelf --set-rpath '$ORIGIN/../lib' "$BASS_APPDIR/usr/bin/$SCANNER_NAME"
    fi
    local -a deploy_args=(
        --appdir "$BASS_APPDIR"
        --executable "$BASS_APPDIR/usr/bin/$BINARY_NAME"
        --desktop-file "$BASS_APPDIR/bass-studio.desktop"
        --icon-file "$BASS_APPDIR/bass-studio.png"
    )
    if [[ -n "${LINUXDEPLOY_PLUGIN_GTK:-}" ]]; then
        deploy_args+=(--plugin gtk)
    fi
    run_appimage_tool "$LINUXDEPLOY" "${deploy_args[@]}"
    chmod -R u+w "$BASS_APPDIR" 2>/dev/null || true
}

package_appdir() {
    local tool="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
    if [[ -z "$tool" ]]; then
        tool="$(fetch_appimage "appimagetool-${ARCH}.AppImage" \
            "https://github.com/AppImage/appimagetool/releases/download/${LINUXDEPLOY_VERSION}/appimagetool-${ARCH}.AppImage")"
    fi
    log "Creating AppImage with appimagetool"
    run_appimage_tool "$tool" "$BASS_APPDIR" "$OUTPUT_DIR/$APPIMAGE_NAME"
}

VERSION="$(
    git -C "$PROJECT_ROOT" describe --tags --always --dirty 2>/dev/null \
        || echo "dev"
)"
VERSION="${VERSION#v}"
APPIMAGE_NAME="BassStudio-${VERSION}-${ARCH}.AppImage"

if [[ ! -f "$ICON_FILE" ]]; then
    echo "error: icon not found at $ICON_FILE" >&2
    exit 1
fi

ensure_dist
rm -f "$OUTPUT_DIR/$APPIMAGE_NAME"
stage_appdir
bundle_python_if_needed "$BASS_APPDIR/usr/bin/$BINARY_NAME"
[[ -f "$BASS_APPDIR/usr/bin/$SCANNER_NAME" ]] && bundle_python_if_needed "$BASS_APPDIR/usr/bin/$SCANNER_NAME"
bundle_extra_ldd_libs "$BASS_APPDIR/usr/bin/$BINARY_NAME"

set +e
bundle_with_linuxdeploy
deploy_rc=$?
set -e

if [[ $deploy_rc -eq 0 ]]; then
    bundle_python_if_needed "$BASS_APPDIR/usr/bin/$BINARY_NAME"
    bundle_extra_ldd_libs "$BASS_APPDIR/usr/bin/$BINARY_NAME"
    chmod -R u+w "$BASS_APPDIR" 2>/dev/null || true
    if command -v patchelf >/dev/null 2>&1; then
        patchelf --set-rpath '$ORIGIN/../lib' "$BASS_APPDIR/usr/bin/$BINARY_NAME" 2>/dev/null || true
        [[ -f "$BASS_APPDIR/usr/bin/$SCANNER_NAME" ]] && \
            patchelf --set-rpath '$ORIGIN/../lib' "$BASS_APPDIR/usr/bin/$SCANNER_NAME" 2>/dev/null || true
    fi
else
    log "warning: linuxdeploy exited with rc=$deploy_rc"
fi

package_appdir

if [[ ! -f "$OUTPUT_DIR/$APPIMAGE_NAME" ]]; then
    alt="$(find "$OUTPUT_DIR" -maxdepth 1 -name '*.AppImage' -type f | head -1)"
    if [[ -n "$alt" ]]; then
        mv -f "$alt" "$OUTPUT_DIR/$APPIMAGE_NAME"
    fi
fi

if [[ ! -f "$OUTPUT_DIR/$APPIMAGE_NAME" ]]; then
    echo "error: AppImage was not created" >&2
    exit 1
fi

chmod +x "$OUTPUT_DIR/$APPIMAGE_NAME"
log "Wrote $OUTPUT_DIR/$APPIMAGE_NAME ($(du -h "$OUTPUT_DIR/$APPIMAGE_NAME" | awk '{print $1}'))"
log "Run: APPIMAGE_EXTRACT_AND_RUN=1 $OUTPUT_DIR/$APPIMAGE_NAME"

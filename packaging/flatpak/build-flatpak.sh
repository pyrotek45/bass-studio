#!/usr/bin/env bash
# Build and install the Bass Studio Flatpak locally.
#
# Fast path (default): package an existing CMake dist/ tree.
#   ./packaging/flatpak/build-flatpak.sh --bundle
#
# Full source build inside the Flatpak SDK (slow):
#   ./packaging/flatpak/build-flatpak.sh --from-source
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_ROOT/build}"
DIST_DIR="${DIST_DIR:-$BUILD_DIR/dist}"
STAGING_DIR="$SCRIPT_DIR/.staging"
FLATPAK_BUILD_DIR="${FLATPAK_BUILD_DIR:-$PROJECT_ROOT/build/flatpak}"
ICON_SRC="${ICON_SRC:-$PROJECT_ROOT/res/icons/daw_icon.png}"
RUNTIME_VERSION="${FLATPAK_RUNTIME_VERSION:-24.08}"
MODE=bundle
DO_INSTALL=1
FORCE_CLEAN=0
USER_ARCH=""

usage() {
    sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
    echo "  --arch ARCH   x86_64 or aarch64 (default: host)" >&2
    exit "${1:-0}"
}

log() { echo "==> $*" >&2; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --bundle) MODE=bundle; shift ;;
        --from-source) MODE=source; shift ;;
        --no-install) DO_INSTALL=0; shift ;;
        --force-clean) FORCE_CLEAN=1; shift ;;
        --arch)
            USER_ARCH="$2"
            shift 2
            ;;
        -h|--help) usage 0 ;;
        *) echo "Unknown option: $1" >&2; usage 1 ;;
    esac
done

on_nixos() {
    [[ -f /etc/NIXOS ]] || [[ -n "${NIX_PATH:-}" ]] || grep -q '^ID=nixos' /etc/os-release 2>/dev/null
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "error: required command '$1' not found" >&2
        exit 1
    }
}

if ! command -v flatpak-builder >/dev/null 2>&1; then
    if on_nixos && command -v nix-shell >/dev/null 2>&1; then
        log "flatpak-builder not in PATH; re-running via nix-shell"
        exec nix-shell -p flatpak flatpak-builder appstream patchelf --run "$(printf '%q ' "$0" "$@")"
    fi
fi

need_cmd flatpak
need_cmd flatpak-builder
need_cmd patchelf
need_cmd ldd

# shellcheck source=../linux/arch.sh
source "$SCRIPT_DIR/../linux/arch.sh"
if [[ -n "$USER_ARCH" ]]; then
    LINUX_ARCH="$USER_ARCH"
    export LINUX_ARCH
fi
linux_arch_init
log "Target architecture: ${LINUX_ARCH} (flatpak: ${FLATPAK_ARCH})"

# glibc and GUI/audio stacks come from the Freedesktop runtime — never bundle them.
is_runtime_lib() {
    local base="$1"
    case "$base" in
        ld-linux*|libc.so*|libm.so*|libpthread.so*|libdl.so*|librt.so*|libresolv.so*| \
        libgcc_s.so*|libutil.so*|libnsl.so*|libnss_*.so*|libX11.so*|libXext.so*|libXrender.so*| \
        libxcb*.so*|libXfixes.so*|libXcursor.so*|libXrandr.so*|libXinerama.so*|libXdamage.so*| \
        libXcomposite.so*|libXi.so*|libgtk-3.so*|libgdk-3.so*|libgdk_pixbuf-2.0.so*| \
        libpango-1.0.so*|libpangocairo-1.0.so*|libpangoft2-1.0.so*|libcairo.so*|libharfbuzz.so*| \
        libatk-1.0.so*|libatk-bridge-2.0.so*|libatspi.so*|libgio-2.0.so*|libgobject-2.0.so*| \
        libglib-2.0.so*|libgmodule-2.0.so*|libepoxy.so*|libfontconfig.so*|libfreetype.so*| \
        libfribidi.so*|libpixman-1.0.so*|libpng16.so*|libjpeg.so*|libz.so*|libbz2.so*| \
        libexpat.so*|libffi.so*|libpcre2-8.so*|libdbus-1.so*|libwayland*.so*|libxkbcommon.so*| \
        libGL.so*|libGLX.so*|libGLdispatch.so*|libEGL.so*|libdrm.so*|libgbm.so*| \
        libasound.so*|libpulse*.so*|libpipewire*.so*|libudev.so*|libsystemd.so*| \
        libmount.so*|libblkid.so*|libselinux.so*|libcap.so*|libbrotli*.so*|libgraphite2.so*| \
        libthai.so*|libdatrie.so*|libxml2.so*|libsqlite3.so*|libjson-glib-1.0.so*| \
        libtinysparql*.so*|libcloudproviders.so*)
            return 0 ;;
    esac
    return 1
}

read_interpreter() {
    patchelf --print-interpreter "$1" 2>/dev/null || true
}

should_bundle_lib() {
    local lib="$1"
    [[ -n "$lib" && -f "$lib" ]] || return 1
    local base
    base="$(basename "$lib")"
    is_runtime_lib "$base" && return 1
    case "$lib" in
        /lib/*|/lib64/*|/usr/lib/*|/usr/lib64/*) return 1 ;;
        /nix/store/*/glibc-*/*|/nix/store/*/glibc-*/lib/*) return 1 ;;
    esac
    case "$lib" in
        /nix/store/*) return 0 ;;
        "$BUILD_DIR"/*|"$PROJECT_ROOT"/*) return 0 ;;
        "$HOME"/*) return 0 ;;
    esac
    # Debian/Ubuntu: bundle only LLVM C++ runtime, python, and project deps (e.g. soxr).
    case "$base" in
        libc++.so*|libc++abi.so*|libunwind.so*|libpython*.so*|libsoxr*.so*)
            return 0 ;;
    esac
    return 1
}

bundle_binary_for_flatpak() {
    local bin="$1"
    local libdir="$STAGING_DIR/lib"
    mkdir -p "$libdir"

    local interp
    interp="$(read_interpreter "$bin")"
    if [[ "$interp" == /nix/store/* ]] || [[ ! -f "$interp" ]]; then
        patchelf --set-interpreter "$FLATPAK_LD_LINUX" "$bin"
    fi
    patchelf --set-rpath '$ORIGIN/lib' "$bin"

    local -A seen=()
    local queue=("$bin")
    while ((${#queue[@]} > 0)); do
        local current="${queue[0]}"
        queue=("${queue[@]:1}")
        local lib
        while IFS= read -r lib; do
            should_bundle_lib "$lib" || continue
            local base dest
            base="$(basename "$lib")"
            dest="$libdir/$base"
            if [[ -z "${seen[$lib]:-}" ]]; then
                cp -Ln "$lib" "$dest"
                chmod u+w "$dest" 2>/dev/null || true
                seen[$lib]=1
                queue+=("$dest")
            fi
        done < <(ldd "$current" 2>/dev/null | awk '/=> \// {print $3} /^\// {print $1}')
    done
}

relink_bundled_libs() {
    local so
    for so in "$STAGING_DIR/lib"/*; do
        [[ -f "$so" ]] || continue
        is_runtime_lib "$(basename "$so")" && continue
        patchelf --set-rpath '$ORIGIN' "$so" 2>/dev/null || true
    done
}

fix_flatpak_user_exports() {
    local exports="${FLATPAK_USER_EXPORTS:-$HOME/.local/share/flatpak/exports}"
    [[ -d "$exports" ]] || return 0
    local icons="${exports}/share/icons/hicolor"
    local index="${icons}/index.theme"
    if [[ -w "$exports" ]] && { [[ ! -e "$index" ]] || [[ -w "$index" ]]; }; then
        return 0
    fi
    log "Making Flatpak exports writable (${exports})"
    chmod -R u+w "$exports" 2>/dev/null || true
    if [[ -e "$index" && ! -w "$index" ]] && command -v sudo >/dev/null 2>&1; then
        sudo chmod -R u+w "$exports" 2>/dev/null || true
    fi
}

ensure_flathub() {
    if ! flatpak remote-list | grep -q '^flathub'; then
        log "Adding flathub remote"
        flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    fi
}

ensure_runtime() {
    ensure_flathub
    log "Installing Flatpak runtime ${RUNTIME_VERSION} / ${FLATPAK_ARCH} (if missing)"
    flatpak install -y --arch="${FLATPAK_ARCH}" flathub \
        "org.freedesktop.Platform//${RUNTIME_VERSION}" \
        "org.freedesktop.Platform.Locale//${RUNTIME_VERSION}" || true
}

ensure_sdk() {
    ensure_flathub
    log "Installing Flatpak SDK ${RUNTIME_VERSION} / ${FLATPAK_ARCH} (if missing)"
    flatpak install -y --arch="${FLATPAK_ARCH}" flathub \
        "org.freedesktop.Sdk//${RUNTIME_VERSION}" \
        "org.freedesktop.Sdk.Extension.llvm20//${RUNTIME_VERSION}" || true
}

ensure_dist() {
    if [[ -f "$DIST_DIR/bass" && -d "$DIST_DIR/res" ]]; then
        return 0
    fi
    log "Building dist-bundle-linux in $BUILD_DIR"
    need_cmd cmake
    if [[ ! -f "$BUILD_DIR/build.ninja" ]]; then
        echo "error: configure the project first (see packaging/flatpak/README.md)" >&2
        exit 1
    fi
    cmake --build "$BUILD_DIR" --target dist-bundle-linux
    if [[ ! -f "$DIST_DIR/bass" ]]; then
        echo "error: $DIST_DIR/bass missing after dist-bundle-linux" >&2
        exit 1
    fi
    local dist_arch
    dist_arch="$(linux_arch_from_binary "$DIST_DIR/bass")" || true
    if [[ -n "${dist_arch:-}" && "$dist_arch" != "$LINUX_ARCH" ]]; then
        echo "error: dist binary is ${dist_arch} but packaging target is ${LINUX_ARCH}" >&2
        echo "  Reconfigure and rebuild for the target arch, or pass --arch ${dist_arch}" >&2
        exit 1
    fi
}

linux_arch_from_binary() {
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

stage_bundle() {
    rm -rf "$STAGING_DIR"
    mkdir -p "$STAGING_DIR"
    ensure_dist

    log "Staging dist into $STAGING_DIR"
    cp -a "$DIST_DIR/bass" "$DIST_DIR/daw-pluginscanner" "$STAGING_DIR/"
    cp -a "$DIST_DIR/lib" "$DIST_DIR/res" "$DIST_DIR/defaults" "$STAGING_DIR/"
    if [[ -d "$DIST_DIR/docs" ]]; then
        cp -a "$DIST_DIR/docs" "$STAGING_DIR/"
    fi
    rm -f "$STAGING_DIR"/*.debug 2>/dev/null || true

    install -Dm644 "$ICON_SRC" "$SCRIPT_DIR/com.bassstudio.BassStudio.png"

    log "Bundling host-specific libraries (if any)"
    bundle_binary_for_flatpak "$STAGING_DIR/bass"
    bundle_binary_for_flatpak "$STAGING_DIR/daw-pluginscanner"
    relink_bundled_libs
}

run_builder() {
    local manifest="$1"
    local args=(--arch="${FLATPAK_ARCH}")
    if on_nixos && [[ "${FLATPAK_BUILDER_DISABLE_ROFILES_FUSE:-1}" == "1" ]]; then
        args+=(--disable-rofiles-fuse)
    fi
    if [[ "$FORCE_CLEAN" -eq 1 ]]; then
        args+=(--force-clean)
    fi
    if [[ "$DO_INSTALL" -eq 1 ]]; then
        fix_flatpak_user_exports
        args+=(--user --install)
    fi
    if [[ "$FORCE_CLEAN" -eq 1 ]]; then
        rm -rf "$FLATPAK_BUILD_DIR"
    fi
    mkdir -p "$FLATPAK_BUILD_DIR"
    (cd "$SCRIPT_DIR" && flatpak-builder "${args[@]}" "$FLATPAK_BUILD_DIR" "$manifest")
}

case "$MODE" in
    bundle)
        ensure_runtime
        stage_bundle
        run_builder "com.bassstudio.BassStudio.bundle.yml"
        ;;
    source)
        ensure_runtime
        ensure_sdk
        install -Dm644 "$ICON_SRC" "$SCRIPT_DIR/com.bassstudio.BassStudio.png"
        run_builder "com.bassstudio.BassStudio.yml"
        ;;
esac

if [[ "$DO_INSTALL" -eq 1 ]]; then
    log "Installed. Run: flatpak run com.bassstudio.BassStudio"
fi

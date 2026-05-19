# Shared Linux architecture detection for packaging scripts (AppImage, Flatpak).
# Usage: source "$(dirname "$0")/arch.sh" && linux_arch_init
#
# Override with LINUX_ARCH or ARCH=x86_64|aarch64 before calling linux_arch_init.

linux_arch_init() {
    local raw="${LINUX_ARCH:-${ARCH:-$(uname -m)}}"
    case "$raw" in
        x86_64 | amd64 | x64)
            LINUX_ARCH=x86_64
            FLATPAK_ARCH=x86_64
            ;;
        aarch64 | arm64)
            LINUX_ARCH=aarch64
            FLATPAK_ARCH=aarch64
            ;;
        *)
            echo "error: unsupported Linux architecture: ${raw} (use x86_64 or aarch64)" >&2
            return 1
            ;;
    esac
    export LINUX_ARCH FLATPAK_ARCH ARCH="${ARCH:-$LINUX_ARCH}"

    case "$LINUX_ARCH" in
        x86_64)
            LINUX_GNU_TRIPLET=x86_64-linux-gnu
            FLATPAK_LD_LINUX=/lib/x86_64-linux-gnu/ld-linux-x86-64.so.2
            ;;
        aarch64)
            LINUX_GNU_TRIPLET=aarch64-linux-gnu
            FLATPAK_LD_LINUX=/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
            ;;
    esac
    export LINUX_GNU_TRIPLET FLATPAK_LD_LINUX
}

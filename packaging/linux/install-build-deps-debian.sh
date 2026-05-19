#!/usr/bin/env bash
# Install packages needed to build Bass Studio and produce an AppImage on Debian/Ubuntu.
# Run: sudo ./packaging/linux/install-build-deps-debian.sh
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Run as root: sudo $0" >&2
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
    build-essential \
    cmake \
    ninja-build \
    clang \
    lld \
    git \
    python3 \
    pkg-config \
    chrpath \
    patchelf \
    file \
    wget \
    curl \
    zsync \
    fuse3 \
    libfuse2 \
    squashfs-tools \
    libx11-dev \
    libxrandr-dev \
    libxinerama-dev \
    libxcursor-dev \
    libxi-dev \
    libgl1-mesa-dev \
    libasound2-dev \
    libgtk-3-dev \
    libdbus-1-dev \
    libssl-dev \
    zlib1g-dev \
    libbz2-dev \
    libdrm-dev \
    libxkbcommon-dev \
    libffi-dev \
    libexpat1-dev \
    libncurses-dev

echo "Done. Clone daw-deps, then configure and build (see packaging/linux/README.md)."

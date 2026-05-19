#!/usr/bin/env bash
# Debian/Ubuntu packages to build Bass Studio and produce/install the Flatpak.
# Run: sudo ./packaging/flatpak/install-build-deps-debian.sh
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
    python3-dev \
    pkg-config \
    chrpath \
    patchelf \
    file \
    wget \
    curl \
    flatpak \
    flatpak-builder \
    appstream \
    libflatpak-dev \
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

if ! flatpak remote-list | grep -q '^flathub'; then
    flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
fi

echo "Done. Build dist, then: ./packaging/flatpak/build-flatpak.sh --bundle"

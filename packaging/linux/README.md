# Linux AppImage packaging

Produces a portable **x86_64** or **aarch64** AppImage with binaries, `res/`, `defaults/`, bundled libraries (via [linuxdeploy](https://github.com/linuxdeploy/linuxdeploy)), and optional Suil LV2 UI modules.

Architecture is detected from the host (`uname -m`) or set with `ARCH` / `--arch` (see `packaging/linux/arch.sh`).

## Debian / Ubuntu

```bash
sudo ./packaging/linux/install-build-deps-debian.sh

# Sibling checkout of daw-deps (required)
git clone --recurse-submodules https://github.com/nidefawl/daw-deps.git ../daw-deps

export CC=clang CXX=clang++ LD=ld.lld
python3 ../daw-deps/build.py ../build-deps ../build-deps/install -release

cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DPROJECT_DEPS_PATH:PATH="$PWD/../daw-deps" \
  -DPROJECT_DEPS_INSTALL_PATH:PATH="$PWD/../build-deps/install" \
  -DPROJECT_DIST_INCLUDE_RUNTIMES=ON \
  -DPROJECT_BUILD_TESTS=OFF \
  -DPROJECT_BUILD_PLUGINS=OFF

cmake --build build --target dist-appimage
# Output: build/appimage/BassStudio-<version>-<arch>.AppImage
```

ARM64:

```bash
./packaging/linux/build-appimage.sh --arch aarch64
```

Run on machines without FUSE (or in CI):

```bash
APPIMAGE_EXTRACT_AND_RUN=1 ./build/appimage/BassStudio-*-*.AppImage
```

## NixOS / nix-shell

```bash
nix-shell default.nix
bass-setup-deps
bass-configure -DPROJECT_DIST_INCLUDE_RUNTIMES=ON
bass-build
bass-appimage
```

`default.nix` includes `file`, `wget`, and `squashfs` tools; `build-appimage.sh` downloads linuxdeploy AppImages automatically.

## CMake targets

| Target | Purpose |
|--------|---------|
| `dist-bundle-linux` | Strip binaries, `res/`, `defaults/data.zip`, `libsoxr`, optional `libc++`, fix rpath |
| `dist-installer` | Same + `.tar.gz` |
| `dist-appimage` | `dist-bundle-linux` + `packaging/linux/build-appimage.sh` |

## Layout inside the AppImage

```
AppDir/
  AppRun              # sets LD_LIBRARY_PATH, runs usr/bin/bass from usr/
  bass-studio.desktop
  usr/bin/bass
  usr/bin/daw-pluginscanner
  usr/lib/            # soxr, libc++, linuxdeploy-bundled deps
  usr/lib/suil-0/     # when Suil modules were found at build time
  usr/res/
  usr/defaults/
```

## Troubleshooting

- **FUSE / appimagetool errors**: use `APPIMAGE_EXTRACT_AND_RUN=1` or install `fuse3` / `libfuse2`.
- **Missing `file` command**: required by appimagetool; install `file` package.
- **Empty UI / missing fonts**: ensure `dist-bundle-linux` ran (`build/dist/res` must exist).
- **LV2 UI bridges**: set `SUIL_MODULE_DIR` when building the AppImage (Nix dev shell sets this automatically).

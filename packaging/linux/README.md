# Linux AppImage packaging

Bass Studio’s Linux release layout is produced by CMake target `dist-installer` (`build/dist/`). The script here wraps that tree into a single portable AppImage.

## Quick start

```bash
# From repo root, in nix-shell or your dev environment:
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo ...
cmake --build build --target dist-installer

# Package (needs appimagetool or linuxdeploy)
chmod +x packaging/linux/build-appimage.sh
./packaging/linux/build-appimage.sh
# or build dist and AppImage in one step:
./packaging/linux/build-appimage.sh --build
```

Output: `build/appimage/BassStudio-<version>-x86_64.AppImage`

## Tools

| Tool | Nix package | Notes |
|------|-------------|--------|
| [appimagetool](https://github.com/AppImage/AppImageKit) | `appimagekit` | Simpler; uses the AppDir layout the script builds |
| [linuxdeploy](https://github.com/linuxdeploy/linuxdeploy) + plugin | `linuxdeploy`, `linuxdeploy-plugin-appimage` | May bundle extra host libraries |

Set `LINUXDEPLOY` / `LINUXDEPLOY_PLUGIN_APPIMAGE` if the binaries are not on `PATH`.

## CMake target

When building on Linux with Clang:

```bash
cmake --build build --target dist-appimage
```

This runs `dist-installer` first, then `packaging/linux/build-appimage.sh`.

## Nix

`default.nix` at the repo root builds the tar.gz installer via `dist-installer`. To experiment with AppImage inside Nix, add `appimagekit` to `nativeBuildInputs` and run the script against `build/dist` after a normal build.

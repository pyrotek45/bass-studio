# Flatpak packaging

App ID: **`com.bassstudio.BassStudio`**

Supported CPU architectures: **x86_64** and **aarch64** (auto-detected from the host or `build/dist/` binary).

## Debian / Ubuntu

```bash
sudo ./packaging/flatpak/install-build-deps-debian.sh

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

cmake --build build --target dist-bundle-linux
./packaging/flatpak/build-flatpak.sh --bundle
flatpak run com.bassstudio.BassStudio
```

ARM64 example:

```bash
./packaging/flatpak/build-flatpak.sh --bundle --arch aarch64
```

Or in one step after configure:

```bash
cmake --build build --target dist-flatpak
```

On Debian/Ubuntu, `flatpak`, `flatpak-builder`, and `appstream` are installed by the deps script.
The bundle step only copies non-runtime libraries (e.g. `libc++`, `libsoxr`, `libpython`) when needed.

## NixOS

```bash
nix-shell -p flatpak flatpak-builder appstream patchelf
# configure + build dist-bundle-linux (see project README / default.nix)
./packaging/flatpak/build-flatpak.sh --bundle
```

Nix-linked binaries get the Freedesktop `ld-linux` interpreter and `/nix/store` libraries
bundled automatically (glibc and GTK stacks are **not** copied — those come from the runtime).

## Full build inside Flatpak SDK

Clones and builds `daw-deps`, then Bass Studio (slow; works the same on Debian and NixOS):

```bash
./packaging/flatpak/build-flatpak.sh --from-source
```

## Audio

ALSA clients are routed to PulseAudio/PipeWire via `/app/etc/asound.conf` (see `asound.conf`).

## Troubleshooting

| Issue | Fix |
|-------|-----|
| `Permission denied` on `~/.local/share/flatpak/exports` | `chmod -R u+w ~/.local/share/flatpak/exports` then re-run `build-flatpak.sh` |
| `flatpak-builder` not found (NixOS) | Script re-runs via `nix-shell`; or install tools in your environment |
| `rofiles-fuse` / FUSE errors (NixOS) | Default on NixOS; set `FLATPAK_BUILDER_DISABLE_ROFILES_FUSE=0` to try FUSE |
| ALSA / PCM errors at startup | Ensure PipeWire or PulseAudio is running on the host |
| Missing `res/` in dist | Use `dist-bundle-linux`, not raw `dist-strip` only |

## Uninstall

```bash
flatpak uninstall --user com.bassstudio.BassStudio
```

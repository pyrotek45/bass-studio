{ pkgs ? import <nixpkgs> { }
, localDawDeps ? null
}:

let
  llvm = pkgs.llvmPackages_19;

  dawDepsSrc =
    if localDawDeps != null then
      localDawDeps
    else
      pkgs.fetchFromGitHub {
        owner = "nidefawl";
        repo = "daw-deps";
        rev = "fd3895c1dbe63315e698490e528cb39ef58cd6fb";
        hash = "sha256-x/aADnKS9vzBAGNgr+PhjsR7ePLNxEVgoc4HN7qkQ0o=";
        fetchSubmodules = true;
      };

  linuxDeps = with pkgs; [
    xorg.libX11
    xorg.libXrandr
    xorg.libXinerama
    xorg.libXcursor
    xorg.libXi
    alsa-lib
    gtk3
    dbus
    libGL
    openssl
    zlib
    bzip2
    wayland
    wayland-scanner
    wayland-protocols
    libxkbcommon
    libdrm
    mesa
    expat
    libffi
    ncurses
    python3Packages.setuptools
    lilv
    lv2
    suil
  ];

  nativeDeps = with pkgs; [
    llvm.clang
    llvm.lld
    cmake
    ninja
    python3
    pkg-config
    git
    chrpath
    patchelf
    makeWrapper
    appimagekit
  ];

  bassSrc = pkgs.lib.cleanSourceWith {
    src = ./.;
    filter =
      path: type:
      let
        name = builtins.baseNameOf path;
      in
      !(name == "build"
        || name == "deps-build"
        || name == "deps-install"
        || name == "daw-deps-src"
        || name == "result");
  };

  bassStudio = pkgs.stdenv.mkDerivation rec {
    pname = "bass-studio";
    version = "0.7.0";
    src = bassSrc;

    nativeBuildInputs = nativeDeps;
    buildInputs = linuxDeps;

    # Large vendored dependency build + DAW link
    enableParallelBuilding = true;

    configurePhase = ''
      runHook preConfigure

      export CC="${llvm.clang}/bin/clang"
      export CXX="${llvm.clang}/bin/clang++"
      export LD="${llvm.lld}/bin/ld.lld"

      rm -rf build deps-build deps-install

      # cleanSource drops .git; CMake requires git describe for version metadata.
      if ! git -C . rev-parse 2>/dev/null; then
        git init -q
        git config user.email "nix@localhost"
        git config user.name "Nix"
        git add -A
        git commit -q -m "nix-build"
      fi

      mkdir -p deps-build deps-install
      export DAW_DEPS="$PWD/daw-deps-src"
      cp -r ${dawDepsSrc}/. "$DAW_DEPS/"
      chmod -R u+w "$DAW_DEPS"
      python3 "$DAW_DEPS/build.py" deps-build deps-install -release

      cmake -S . -B build -G Ninja \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo \
        -DPROJECT_DEPS_PATH:PATH="$DAW_DEPS" \
        -DPROJECT_DEPS_INSTALL_PATH:PATH=$(pwd)/deps-install \
        -DPROJECT_BUILD_CLI_HOST=OFF \
        -DPROJECT_BUILD_TESTS=OFF \
        -DPROJECT_BUILD_TESTS_UI=OFF \
        -DPROJECT_BUILD_BENCHMARKS=OFF \
        -DPROJECT_BUILD_PLUGINS=OFF \
        -DPROJECT_DIST_INCLUDE_RUNTIMES=ON \
        -DPROJECT_ENABLE_LV2=ON

      runHook postConfigure
    '';

    buildPhase = ''
      runHook preBuild
      cmake --build build --target dist-installer
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      appRoot=$out/libexec/bass-studio
      mkdir -p "$appRoot" "$out/bin"
      cp -a build/dist/* "$appRoot/"
      if [ ! -d "$appRoot/res" ]; then
        cp -a $src/res "$appRoot/res"
      fi

      makeWrapper "$appRoot/bass" "$out/bin/bass" \
        --chdir "$appRoot" \
        --prefix LD_LIBRARY_PATH : "$appRoot/lib"

      if [ -f "$appRoot/daw-pluginscanner" ]; then
        makeWrapper "$appRoot/daw-pluginscanner" "$out/bin/bass-pluginscanner" \
          --chdir "$appRoot" \
          --prefix LD_LIBRARY_PATH : "$appRoot/lib"
      fi

      mkdir -p "$out/share/applications"
      cat > "$out/share/applications/bass-studio.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Bass Studio
Exec=bass
Categories=AudioVideo;Audio;
EOF

      runHook postInstall
    '';

    meta = with pkgs.lib; {
      description = "DAW supporting VST2 and CLAP plugins";
      homepage = "https://github.com/nidefawl/bass-studio";
      license = licenses.free;
      platforms = [ "x86_64-linux" ];
      mainProgram = "bass";
    };
  };

  # Development shell: same toolchain, builds in the working tree (not the store).
  devShell = pkgs.mkShell {
    nativeBuildInputs = nativeDeps;
    buildInputs = linuxDeps;

    shellHook = ''
      export CC="${llvm.clang}/bin/clang"
      export CXX="${llvm.clang}/bin/clang++"
      export LD="${llvm.lld}/bin/ld.lld"
      export SUIL_MODULE_DIR="${pkgs.suil}/lib/suil-0"
      export PKG_CONFIG_PATH="${pkgs.suil}/lib/pkgconfig:${pkgs.lilv}/lib/pkgconfig:${pkgs.lv2}/lib/pkgconfig:''${PKG_CONFIG_PATH:-}"

      export PROJECT_ROOT="$(pwd)"
      export DEPS_ROOT="''${DEPS_ROOT:-$(dirname "$PROJECT_ROOT")/daw-deps}"
      export BUILD_DEPS_DIR="''${BUILD_DEPS_DIR:-$(dirname "$PROJECT_ROOT")/build-deps}"
      export INSTALL_DEPS="''${INSTALL_DEPS:-$BUILD_DEPS_DIR/install}"
      export BUILD_DIR="$PROJECT_ROOT/build"

      bass-setup-deps() {
        if [ ! -f "$DEPS_ROOT/build.py" ]; then
          echo "Missing daw-deps at $DEPS_ROOT"
          echo "  git clone --recurse-submodules https://github.com/nidefawl/daw-deps.git $(dirname "$PROJECT_ROOT")/daw-deps"
          return 1
        fi
        mkdir -p "$BUILD_DEPS_DIR"
        (cd "$BUILD_DEPS_DIR" && python3 "$DEPS_ROOT/build.py" -release)
      }

      bass-configure() {
        if [ ! -d "$INSTALL_DEPS/include" ]; then
          echo "Run bass-setup-deps first."
          return 1
        fi
        export PKG_CONFIG_PATH="${pkgs.suil}/lib/pkgconfig:${pkgs.lilv}/lib/pkgconfig:${pkgs.lv2}/lib/pkgconfig:''${PKG_CONFIG_PATH:-}"
        export SUIL_MODULE_DIR="${pkgs.suil}/lib/suil-0"
        cmake -S "$PROJECT_ROOT" -B "$BUILD_DIR" -G Ninja \
          -DCMAKE_BUILD_TYPE=RelWithDebInfo \
          -DPROJECT_DEPS_PATH:PATH="$DEPS_ROOT" \
          -DPROJECT_DEPS_INSTALL_PATH:PATH="$INSTALL_DEPS" \
          -DSUIL_MODULE_DIR="${pkgs.suil}/lib/suil-0" \
          -DPROJECT_BUILD_CLI_HOST=OFF \
          -DPROJECT_BUILD_TESTS=OFF \
          -DPROJECT_BUILD_TESTS_UI=OFF \
          -DPROJECT_BUILD_BENCHMARKS=OFF \
          -DPROJECT_BUILD_PLUGINS=OFF
      }

      bass-build() {
        cmake --build "$BUILD_DIR" --target bass pluginscanner
      }

      bass-build-all() {
        cmake --build "$BUILD_DIR" --target dist-installer
      }

      bass-appimage() {
        cmake --build "$BUILD_DIR" --target dist-appimage
      }

      bass-run() {
        local exe
        exe=$(ls "$PROJECT_ROOT/run"/bass-clang-* 2>/dev/null | head -1)
        if [ -z "$exe" ]; then
          echo "No binary in run/. Run: bass-build"
          return 1
        fi
        export SUIL_MODULE_DIR="${pkgs.suil}/lib/suil-0"
        (cd "$PROJECT_ROOT/run" && exec "./$(basename "$exe")" "$@")
      }

      bass-install-local() {
        local prefix="$HOME/.local/share/bass-studio"
        local bindir="$HOME/.local/bin"
        local exe
        exe=$(ls "$PROJECT_ROOT/run"/bass-clang-* 2>/dev/null | head -1)
        if [ -z "$exe" ]; then
          echo "Build first: bass-build"
          return 1
        fi
        mkdir -p "$prefix/run" "$bindir"
        cp -a "$PROJECT_ROOT/run/." "$prefix/run/"
        rm -rf "$prefix/res"
        cp -a "$PROJECT_ROOT/res" "$prefix/res"
        cat > "$bindir/bass" <<EOF
#!/bin/sh
cd "$prefix/run" && exec "$prefix/run/$(basename "$exe")" "\$@"
EOF
        chmod +x "$bindir/bass"
        echo "Installed dev build: $bindir/bass"
      }

      bass-install() {
        nix-env -i -f "$PROJECT_ROOT" -A default
      }

      echo "Bass Studio development shell"
      echo "  DEPS_ROOT=$DEPS_ROOT"
      echo "  INSTALL_DEPS=$INSTALL_DEPS"
      echo ""
      echo "  bass-setup-deps    # first time (slow)"
      echo "  bass-configure && bass-build && bass-run"
      echo ""
      echo "  bass-build-all && bass-appimage   # portable AppImage in build/appimage/"
      echo "  bass-install-local   # install dev build to ~/.local/bin"
      echo "  bass-install         # install from nix store (run nix-build first)"
    '';
  };

in
rec {
  inherit bassStudio devShell;
  default = bassStudio;
}

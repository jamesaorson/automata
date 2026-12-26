{ lib, pkgs, ... }:

let
  pkgConfigLibs = with pkgs; [
    openssl
    zlib
    sqlite
    dbus
    alsa-lib
    libpulseaudio
    pipewire
    wayland
    wayland-protocols
    libxkbcommon
    libdrm
    mesa
    libGL
    libGLU
    libdecor
    vulkan-loader
    vulkan-headers
    libraw
    libheif
  ];
in
{
  environment.sessionVariables = {
    GOTOOLCHAIN = "auto";
    CHROME_EXECUTABLE = "${pkgs.chromium}/bin/chromium";
    PKG_CONFIG_PATH = lib.concatStringsSep ":" [
      (lib.makeSearchPathOutput "dev" "lib/pkgconfig" pkgConfigLibs)
      (lib.makeSearchPathOutput "dev" "share/pkgconfig" pkgConfigLibs)
    ];
  };

  fonts.packages = with pkgs; [
    dejavu_fonts
    liberation_ttf
  ];

  environment.systemPackages = with pkgs; [
    # C/C++, systems, and headless graphics/audio development
    gcc
    (lib.lowPrio clang)
    clang-tools
    lld
    llvm
    gdb
    cmake
    ninja
    meson
    pkg-config
    bazelisk
    autoconf
    automake
    libtool
    m4
    bison
    flex
    binutils
    xvfb-run
    xauth
    weston
    mesa
    vulkan-loader
    vulkan-tools
    vulkan-headers
    libdecor
    wayland
    wayland-protocols
    libxkbcommon
    libdrm
    libGL
    libGLU
    alsa-lib
    libpulseaudio
    pipewire
    dbus

    # Go
    go
    golangci-lint
    gopls
    sqlc
    govulncheck
    air
    goreleaser

    # Rust
    rustup
    cargo-deny
    cargo-audit
    cargo-nextest
    sccache

    # JavaScript, TypeScript, and Web
    nodejs_24
    fnm
    pnpm
    yarn
    bun
    chromium
    markdownlint-cli2
    cspell
    prettier

    # Python
    python3
    uv
    ruff
    pyright

    # Dart and Flutter
    flutter
    dart

    # Lisp, Clojure, and JVM
    (sbcl.withPackages (ps: [ ps.cl-ppcre ]))
    babashka
    clojure
    leiningen
    jdk21
    guile

    # .NET
    dotnet-sdk_10

    # Infrastructure, databases, web servers, media, and Nix/lint tooling
    opentofu
    terraform
    tflint
    ansible
    sops
    age
    docker-compose
    kubectl
    helm
    postgresql
    caddy
    nginx
    certbot
    libraw
    libheif
    exiftool
    restic
    wrk
    nixfmt
    statix
    deadnix
    shellcheck
    shfmt
    actionlint
    rtk
  ];
}

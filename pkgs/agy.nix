{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  zlib,
  openssl,
  alsa-lib,
  glib,
  nss,
  nspr,
}:

let
  version = "1.6.4";
  build = "4620199824064512";

  sources = {
    aarch64-linux = {
      url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-${build}/linux-arm/cli_linux_arm64.tar.gz";
      hash = "sha256-7q3hsrTxO7lQwezuogK6PtNHbdwJo1buRCxxEpM2FWQ=";
    };
    x86_64-linux = {
      url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-${build}/linux-x64/cli_linux_x64.tar.gz";
      hash = "sha256-ZwNMkPvYmlC/R0oQMcKu+KSvkjPum6sIWhA2Ns1Bf/A=";
    };
  };

  srcInfo =
    sources.${stdenv.hostPlatform.system}
      or (throw "Unsupported system for agy: ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "agy";
  inherit version;

  src = fetchurl srcInfo;
  sourceRoot = ".";
  dontStrip = true;

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [
    stdenv.cc.cc.lib
    zlib
    openssl
    alsa-lib
    glib
    nss
    nspr
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 antigravity "$out/bin/agy"
    ln -s agy "$out/bin/antigravity"
    runHook postInstall
  '';

  meta = {
    description = "Antigravity command-line interface";
    homepage = "https://antigravity.google";
    license = lib.licenses.unfree;
    mainProgram = "agy";
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}

{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  zstd,
  zlib,
  openssl,
}:

let
  version = "1.0.116";

  sources = {
    aarch64-linux = {
      url = "https://storage.googleapis.com/grok-build-public-artifacts/cli/grok-${version}-linux-aarch64.zst";
      hash = "sha256-sV7cPOqUA3z7CAT6KVx2w7BEaQ1+eNrKO39rtOUSyus=";
    };
    x86_64-linux = {
      url = "https://storage.googleapis.com/grok-build-public-artifacts/cli/grok-${version}-linux-x86_64.zst";
      hash = "sha256-RNKB0fZK/B+HfbkIQDvPUe3qxQH4KNbyk9Vy3DNYEjM=";
    };
  };

  srcInfo =
    sources.${stdenv.hostPlatform.system}
      or (throw "Unsupported system for grok-cli: ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "grok-cli";
  inherit version;

  src = fetchurl srcInfo;
  dontUnpack = true;
  dontStrip = true;

  nativeBuildInputs = [
    autoPatchelfHook
    zstd
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    zlib
    openssl
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    zstd -dc "$src" > "$out/bin/grok"
    chmod 0755 "$out/bin/grok"
    runHook postInstall
  '';

  meta = {
    description = "Grok Build command-line interface";
    homepage = "https://x.ai";
    license = lib.licenses.unfree;
    mainProgram = "grok";
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}

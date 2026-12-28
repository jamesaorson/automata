{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  zlib,
  openssl,
  vulkan-loader,
  cloudflared,
  chromium,
}:

let
  version = "0.1.18";

  sources = {
    aarch64-linux = {
      url = "https://github.com/pingdotgg/t3code/releases/download/v${version}/t3-${version}-linux-arm64.tar.gz";
      hash = "sha256-LKcEN/o+WrAdsMn5eo1KjpzV93SBVSKBZTbxum7Qm7U=";
    };
    x86_64-linux = {
      url = "https://github.com/pingdotgg/t3code/releases/download/v${version}/t3-${version}-linux-x64.tar.gz";
      hash = "sha256-8OEXyh/ZMZphYdtDL5nbf1HvJtWeHv213TAB6rl/dbI=";
    };
  };

  srcInfo =
    sources.${stdenv.hostPlatform.system}
      or (throw "Unsupported system for t3-cli: ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "t3-cli";
  inherit version;

  src = fetchurl srcInfo;
  dontStrip = true;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    zlib
    openssl
    vulkan-loader
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/libexec/t3" "$out/bin"
    cp -a . "$out/libexec/t3/"
    rm -rf "$out/libexec/t3"/node_modules/@koromix/*/musl_*
    chmod 0755 "$out/libexec/t3/t3"
    makeWrapper "$out/libexec/t3/t3" "$out/bin/t3" \
      --set-default T3CODE_CLOUDFLARED_PATH "${cloudflared}/bin/cloudflared" \
      --set-default T3CODE_BROWSER_PATH "${chromium}/bin/chromium" \
      --set-default T3CODE_TELEMETRY_ENABLED "false"
    runHook postInstall
  '';

  meta = {
    description = "T3 Code headless CLI and server";
    homepage = "https://github.com/pingdotgg/t3code";
    license = lib.licenses.mit;
    mainProgram = "t3";
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}

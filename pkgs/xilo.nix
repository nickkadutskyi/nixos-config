{ pkgs, ... }:
let
  version = "2.0.4";
  release =
    {
      aarch64-darwin = {
        platform = "darwin-arm64";
        hash = "sha256-6iAP2Az4u1bLHs9f8gB1wZt+cvg6KpH9O6TmF54cPDc=";
      };
      x86_64-linux = {
        platform = "linux-amd64";
        hash = "sha256-EabTV/mbOGEk1DC9Wc7LV3qbLy/rPhdDUCMBGndQie8=";
      };
    }
    .${pkgs.stdenv.hostPlatform.system};
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "xilo";
  inherit version;
  src = pkgs.fetchurl {
    url = "https://github.com/stubbedev/xilo/releases/download/v${version}/xilo-${release.platform}.tar.gz";
    hash = release.hash;
  };
  dontUnpack = true;
  dontStrip = true;
  installPhase = ''
    runHook preInstall
    install -d "$out/bin"
    tar -xzf "$src" -C "$out/bin" xilo
    runHook postInstall
  '';
  meta = {
    homepage = "https://github.com/stubbedev/xilo";
    description = "Nix binary cache server and client";
    license = pkgs.lib.licenses.mit;
    mainProgram = "xilo";
    platforms = [
      "aarch64-darwin"
      "x86_64-linux"
    ];
  };
}

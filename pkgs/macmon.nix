{
  lib,
  stdenvNoCC,
  fetchurl,
}:
# The release binary, while Homebrew and nixpkgs are still on older versions.
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "macmon";
  version = "0.13.0";

  src = fetchurl {
    url = "https://github.com/vladkens/macmon/releases/download/v${finalAttrs.version}/macmon-v${finalAttrs.version}-aarch64-apple-darwin.tar.gz";
    sha256 = "e63335d335973f3651f8aeea5192a97dcc1199bbb035f0d87b5173badebdf44d";
  };
  sourceRoot = ".";
  # Keep the release binary's code signature intact.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 "$(find . -type f -name macmon | head -1)" $out/bin/macmon
    runHook postInstall
  '';

  meta = {
    description = "Performance monitor for Apple Silicon";
    homepage = "https://github.com/vladkens/macmon";
    license = lib.licenses.mit;
    platforms = [ "aarch64-darwin" ];
    mainProgram = "macmon";
  };
})

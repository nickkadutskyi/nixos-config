{ pkgs }:
let
  inherit (pkgs) lib stdenvNoCC;
  releases = {
    aarch64-darwin = {
      target = "darwin_arm64";
      hash = "sha256-7TQhCqPAdMHA6GAb2uQJUd7RsEvW6Ftld6hyzBQaQm0=";
    };
    x86_64-linux = {
      target = "linux_amd64";
      hash = "sha256-k9Ug+yjir5vnQOVB4SLgUuLM9Bv7nr5WUdF9DshstK0=";
    };
  };
  release = releases.${stdenvNoCC.hostPlatform.system};
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "silo-agent";
  version = "0.5.0";
  src = pkgs.fetchurl {
    url = "https://github.com/leros1337/silo/releases/download/agent/v${finalAttrs.version}/silo-agent_${finalAttrs.version}_${release.target}.tar.gz";
    inherit (release) hash;
  };

  # Preserve the upstream Developer ID signature for macOS Keychain access.
  sourceRoot = ".";
  dontFixup = true;
  installPhase = ''
    install -Dm755 silo-agent "$out/bin/silo-agent"
    ${lib.optionalString stdenvNoCC.hostPlatform.isDarwin ''
      mkdir -p "$out/libexec"
      cp -R SiloAgent.app "$out/libexec/"
    ''}
  '';

  meta = {
    description = "SSH agent for signing on a paired iPhone";
    homepage = "https://github.com/leros1337/silo";
    license = lib.licenses.mit;
    mainProgram = "silo-agent";
    platforms = builtins.attrNames releases;
  };
})

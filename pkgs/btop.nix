{ pkgs, btop }:
# btop from an open pull request that labels performance (P) and efficiency (E)
# cores and can group them (cpu_cluster_cores in its options). Only on Macs:
# the Linux machines have one kind of core, so they keep the cached build.
# Remove this file and its line in ./default.nix once a release has it:
# https://github.com/aristocratos/btop/pull/1956
if pkgs.stdenv.hostPlatform.isDarwin then
  btop.overrideAttrs {
    src = pkgs.fetchFromGitHub {
      owner = "aristocratos";
      repo = "btop";
      # Head of the pull request on 2026-12-22
      rev = "c35d51847f7a06b92784f5ce5a1fc815f9b777f9";
      hash = "sha256-KBEFaVJ08oIUyYC0tc4axQinmv0qBH3XLjv0FyPQeRA=";
    };
  }
else
  btop

# Local packages, added to pkgs by the overlay in flake.nix, so system and
# Home Manager modules in every layer use them as pkgs.<name>. Packages here
# don't depend on module config; a script that does (e.g. select-project,
# which reads Home Manager settings) stays next to its module.
final: prev: {
  aws_cd_deployments = import ./aws_cd_deployments.nix { pkgs = final; };
  aws_ec2_instances = import ./aws_ec2_instances.nix { pkgs = final; };
  btop = import ./btop.nix {
    pkgs = final;
    inherit (prev) btop;
  };
  claude-worktree = import ./claude-worktree.nix { pkgs = final; };
  devenv-profile = import ./devenv-profile.nix { pkgs = final; };
  list-projects = import ./list-projects.nix { pkgs = final; };
  markdown-preview = import ./markdown-preview { pkgs = final; };
  opencode-worktree = import ./opencode-worktree.nix { pkgs = final; };
  personal-setup = import ./personal-setup.nix { pkgs = final; };
  prune-generations = import ./prune-generations.nix { pkgs = final; };
  rom = import ./rom {
    pkgs = final;
    inherit (prev) rom;
  };
  silo-agent = import ./silo-agent.nix { pkgs = final; };
  sops-edit = import ./sops-edit.nix { pkgs = final; };
  sops-enroll = import ./sops-enroll.nix { pkgs = final; };
  switch = import ./switch.nix { pkgs = final; };
  tizen = import ./tizen.nix { pkgs = final; };
  tizen-sdb = import ./tizen-sdb.nix { pkgs = final; };
}

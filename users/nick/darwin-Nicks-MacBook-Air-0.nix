{ ... }:
{
  imports = [
    ./darwin.nix
  ];

  targets.darwin.defaults."com.superlogical.rex" = {
    "Workspace.terminalPaddingX" = 7.0;
    "Workspace.terminalPaddingY" = 7.0;
    "rex.server.tailnet-hostname" = "mba0-rex";
  };
}

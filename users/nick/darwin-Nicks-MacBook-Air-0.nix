{ ... }:
{
  imports = [
    ./darwin.nix
  ];

  targets.darwin.defaults."com.superlogical.rex" = {
    "rex.server.tailnet-hostname" = "mba0-rex";
  };
}

{ pkgs, ... }:
{
  # Separate socket owners let both probes reach the same HTTPS endpoints
  # through different gateways, even after the default path has changed.
  users.users = {
    probe-home = {
      isSystemUser = true;
      group = "nogroup";
    };
    probe-mini = {
      isSystemUser = true;
      group = "nogroup";
    };
  };

  systemd.services.hotspot-failover = {
    description = "Use mini0 when home IPv4 is unavailable";
    after = [ "network.target" ];
    path = [
      pkgs.iproute2
      pkgs.util-linux
      pkgs.curl
      pkgs.gnugrep
      pkgs.coreutils
    ];
    script = builtins.readFile ./x2400-gateway.sh;
    serviceConfig = {
      Restart = "always";
      RestartSec = 10;
      CapabilityBoundingSet = "CAP_NET_ADMIN CAP_SETUID CAP_SETGID";
      NoNewPrivileges = true;
    };
  };
}

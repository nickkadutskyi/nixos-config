# Leave dhcpcd's main table alone. Tailscale rules run first, and all
# non-default main routes (including LAN and Podman) stay ahead of mini0.
set -euo pipefail
lan=enp0s25
table=240
home=$(id -u probe-home)
mini=$(id -u probe-mini)

remove_rule() {
  while ip -4 rule del pref "$1" lookup "$2" 2>/dev/null; do :; done
}

cleanup() {
  remove_rule 5191 "$table"
  remove_rule 5190 main
  remove_rule 32243 "$table"
  remove_rule 32242 "$table"
  remove_rule 32241 main
  remove_rule 32240 main
  ip -4 route del default via "$MINI_GATEWAY" dev "$lan" table "$table" 2>/dev/null || true
}

online() {
  local ip
  for ip in 1.1.1.1 8.8.8.8; do
    setpriv --reuid="$1" --regid=nogroup --clear-groups \
      curl -q -4fsI --noproxy '*' --max-time 4 "https://$ip/" >/dev/null && return 0
  done
  return 1
}

cleanup
trap cleanup EXIT
trap 'exit 0' TERM INT
ip -4 rule add pref 32240 lookup main suppress_prefixlength 0
ip -4 rule add pref 32241 uidrange "$home-$home" lookup main
ip -4 rule add pref 32242 uidrange "$mini-$mini" lookup "$table"

active=no
while :; do
  if ip -4 -o addr show dev "$lan" | grep -Fq " inet $CLIENT_IP/24 " &&
     ip -4 route show table main default dev "$lan" | grep -q '^default via ' &&
     ! online "$home" &&
     ip -4 route replace default via "$MINI_GATEWAY" dev "$lan" table "$table" &&
     online "$mini"; then
    if [[ $active == no ]]; then
      ip -4 rule add pref 32243 lookup "$table"
      # tailscaled marks its own transport packets to bypass table 52.
      # Preserve specific routes, but beat its main-table rule at 5210.
      ip -4 rule add pref 5190 fwmark 0x80000/0xff0000 lookup main suppress_prefixlength 0
      ip -4 rule add pref 5191 fwmark 0x80000/0xff0000 lookup "$table"
      active=yes
      echo "Using mini0 for outbound IPv4"
    fi
  elif [[ $active == yes ]]; then
    ip -4 rule del pref 5191 lookup "$table"
    ip -4 rule del pref 5190 lookup main
    ip -4 rule del pref 32243 lookup "$table"
    active=no
    echo "Restored DHCP routing"
  fi
  sleep 30
done

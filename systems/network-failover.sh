# mini0's built-in Ethernet is en0 and Wi-Fi is en1.
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
state=/var/run/mini0-ethernet-failures

online() {
  # Use literal IPs so DNS on the preferred interface can't skew the result.
  local ip
  for ip in 1.1.1.1 8.8.8.8; do
    curl -q -4fsI --noproxy '*' --interface "$1" --max-time 4 "https://$ip/" >/dev/null && return 0
  done
  return 1
}

# Only advertise on the reserved Ethernet network, with a direct route
# through en0 to every target. Never forward these addresses onto Wi-Fi.
home_lan() {
  local target
  [[ $(ipconfig getifaddr en0) == "$HOME_ETHERNET_IP" ]] || return 1
  for target in ${OUTAGE_ROUTES//,/ }; do
    route -n get "${target%/32}" | grep -Eq '^[[:space:]]*interface: en0$' || return 1
  done
}

sync_routes() {
  [[ -n ${OUTAGE_ROUTES:-} ]] || return 0
  local desired="" routes
  if [[ $preferred == Wi-Fi ]] && home_lan; then
    desired=$OUTAGE_ROUTES
  fi

  # Tailscale persists advertisements across boots. Reconcile every run,
  # even when the service order is right, preserving unrelated prefixes.
  routes=$(tailscale debug prefs | jq -er --arg managed "$OUTAGE_ROUTES" --arg desired "$desired" '
    .AdvertiseRoutes // [] | . as $old |
    (($old - ($managed | split(","))) + ($desired | split(","))) as $new |
    if ($old | sort) == ($new | sort) then "unchanged" else ($new | join(",")) end
  ')
  if [[ $routes != unchanged ]]; then
    tailscale set --advertise-routes="$routes"
    logger -t network-failover "Outage routes: ${desired:-withdrawn}"
  fi
}

sync_outage() {
  # A PF error must not prevent Tailscale route updates (or vice versa).
  sync_gateway &
  local gateway_pid=$!
  local status=0
  ( sync_routes ) &
  local routes_pid=$!
  wait "$gateway_pid" || status=$?
  wait "$routes_pid" || status=$?
  return "$status"
}

preferred=""
if online en0; then
  rm -f "$state"
  preferred=Ethernet
else
  failures=0
  if [ -s "$state" ]; then
    read -r failures < "$state"
  fi
  if (( failures < 3 )); then
    failures=$((failures + 1))
    echo "$failures" > "$state"
  fi
  if (( failures < 3 )) || ! online en1; then
    sync_outage
    exit 0
  fi
  preferred=Wi-Fi
fi

set_service_order() {
  # Swap only these two slots, preserving other services and their order.
  services=()
  while IFS= read -r name; do
    case "$name" in
      Ethernet) ethernet=${#services[@]} ;;
      Wi-Fi) wifi=${#services[@]} ;;
    esac
    services+=("$name")
  done < <(networksetup -listnetworkserviceorder | sed -nE 's/^\(([0-9]+|\*)\) //p')

  [[ -n ${ethernet:-} && -n ${wifi:-} ]] || return 0
  if [[ $preferred == Ethernet && $ethernet -gt $wifi ]] ||
     [[ $preferred == Wi-Fi && $wifi -gt $ethernet ]]; then
    services[ethernet]=Wi-Fi
    services[wifi]=Ethernet
    networksetup -ordernetworkservices "${services[@]}"
    logger -t network-failover "Preferred $preferred on mini0"
  fi
}

set_service_order
sync_outage

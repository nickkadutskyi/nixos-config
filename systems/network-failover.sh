# mini0's built-in Ethernet is en0 and Wi-Fi is en1.
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
state=/var/run/mini0-ethernet-failures

online() {
  # Use literal IPs so DNS on the preferred interface can't skew the result.
  local ip
  for ip in 1.1.1.1 8.8.8.8; do
    curl -q -4fsI --noproxy '*' --interface "$1" --max-time 4 "https://$ip/" >/dev/null && return 0
  done
  return 1
}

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
    exit 0
  fi
  preferred=Wi-Fi
fi

# Swap only these two slots, preserving other services and their order.
services=()
while IFS= read -r name; do
  case "$name" in
    Ethernet) ethernet=${#services[@]} ;;
    Wi-Fi) wifi=${#services[@]} ;;
  esac
  services+=("$name")
done < <(networksetup -listnetworkserviceorder | sed -nE 's/^\(([0-9]+|\*)\) //p')

[[ -n ${ethernet:-} && -n ${wifi:-} ]] || exit 0
if [[ $preferred == Ethernet && $ethernet -gt $wifi ]] ||
   [[ $preferred == Wi-Fi && $wifi -gt $ethernet ]]; then
  services[ethernet]=Wi-Fi
  services[wifi]=Ethernet
  networksetup -ordernetworkservices "${services[@]}"
  logger -t network-failover "Preferred $preferred on mini0"
fi

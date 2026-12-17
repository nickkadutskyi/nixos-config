# Included in mini0's root launchd job. Use the existing macOS wildcard
# anchors, never reload /etc/pf.conf or disable PF for other consumers.
anchor=com.apple/100.x2400
gateway=/var/run/mini0-hotspot

stop_gateway() {
  if [[ -f $gateway/forwarding ]]; then
    sysctl -w net.inet.ip.forwarding=0
    rm -f "$gateway/forwarding"
  fi
  pfctl -a "$anchor" -f /dev/null
  if [[ -s $gateway/token ]]; then
    pfctl -X "$(<"$gateway/token")"
    rm -f "$gateway/token"
  fi
  rmdir "$gateway"
  logger -t network-failover "Stopped hotspot gateway"
}

sync_gateway() {
  local wifi_ip
  if [[ $preferred != Wi-Fi || -z ${HOTSPOT_CLIENT:-} ]] ||
     ! home_lan || ! wifi_ip=$(ipconfig getifaddr en1) || [[ -z $wifi_ip ]] ||
     ! route -n get default | grep -Eq '^[[:space:]]*interface: en1$'; then
    if [[ -d $gateway ]]; then stop_gateway; fi
    return 0
  fi

  # A detached anchor would leave system-wide forwarding unfiltered.
  if ! pfctl -sr | grep -Fq 'anchor "com.apple/*"' ||
     ! pfctl -sn | grep -Fq 'nat-anchor "com.apple/*"'; then
    if [[ -d $gateway ]]; then stop_gateway; fi
    logger -t network-failover "Missing macOS PF anchors, refusing to forward"
    return 1
  fi
  [[ -d $gateway ]] || mkdir -m 700 "$gateway"
  # The dynamic en1 address follows hotspot reconnects. Filter transit on
  # both physical interfaces, leaving local services and discovery alone.
  pfctl -a "$anchor" -f - <<RULES
nat on en1 inet from $HOTSPOT_CLIENT to any -> $wifi_ip
pass in quick on { en0, en1 } inet to { 224.0.0.0/4, 255.255.255.255, (en0:broadcast), (en1:broadcast) } no state
table <private4> const { 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16 }
pass in quick on en0 inet from $HOTSPOT_CLIENT to ! <private4> no state
block drop in quick on en0 inet to ! $HOME_ETHERNET_IP
block drop in quick on en1 inet to ! $wifi_ip
RULES
  if [[ ! -s $gateway/token ]]; then
    local result token
    result=$(pfctl -E 2>&1)
    token=$(awk '/Token *:/ {print $NF}' <<<"$result")
    [[ $token =~ ^[0-9]+$ ]] || return 1
    echo "$token" > "$gateway/token"
    logger -t network-failover "Started hotspot gateway for $HOTSPOT_CLIENT"
  fi
  if [[ $(sysctl -n net.inet.ip.forwarding) == 0 ]]; then
    touch "$gateway/forwarding"
    sysctl -w net.inet.ip.forwarding=1
  fi
}

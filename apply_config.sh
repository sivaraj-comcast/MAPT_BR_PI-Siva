#!/bin/bash
#set -e

echo "####################################"
echo "$(date)"
echo "####################################"

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$BASE_DIR"

export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH

CONFIG_FILE="$1"

# --- Wait for LAN interface (enx* / eth1) before proceeding ---
LAN_IFACE=$(ip -o link show | awk -F': ' '$2 ~ /^(enx|eth1)/ {print $2; exit}')

if [[ -z "$LAN_IFACE" ]]; then
  echo "⚠️  LAN interface not found — attempting USB bus reset..."
  if [[ -f /sys/bus/usb/devices/usb2/authorized ]]; then
    echo 0 > /sys/bus/usb/devices/usb2/authorized
    sleep 2
    echo 1 > /sys/bus/usb/devices/usb2/authorized
    sleep 5
  fi
  LAN_IFACE=$(ip -o link show | awk -F': ' '$2 ~ /^(enx|eth1)/ {print $2; exit}')
fi

if [[ -z "$LAN_IFACE" ]]; then
  echo "⚠️  LAN interface still not found after USB reset — polling (max 120s)..."
  waited=0
  while [[ -z "$LAN_IFACE" && "$waited" -lt 120 ]]; do
    sleep 5
    waited=$((waited + 5))
    LAN_IFACE=$(ip -o link show | awk -F': ' '$2 ~ /^(enx|eth1)/ {print $2; exit}')
  done
fi

if [[ -n "$LAN_IFACE" ]]; then
  echo "✅ LAN interface ready: $LAN_IFACE"
else
  echo "❌ LAN interface never appeared — proceeding anyway (some steps may fail)"
fi

echo "Applying MAP-T configuration from $BASE_DIR"

bash "$BASE_DIR/generate_mac_ipv6.sh"

bash "$BASE_DIR/generate_config.sh"

bash "$BASE_DIR/jool_apply.sh"

bash "$BASE_DIR/generate_routes.sh"

bash "$BASE_DIR/start_kea_services.sh"

bash "$BASE_DIR/return_policy.sh"

echo "✅ Apply completed"

echo "#########################################"

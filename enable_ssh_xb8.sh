#!/bin/sh
# /nvram/enable_ssh.sh
# Enables SSH access on XB8 on port 2222 and keeps it alive.
# Uses port 2222 to avoid conflict with pmon-managed dropbear on port 22.
# Runs as a background daemon — checks every 5 minutes, re-applies if needed.
# Start after reboot: setsid sh /nvram/enable_ssh.sh &

PORT=2222
LOGF="/rdklogs/logs/enable_ssh.log"
BOOTLOG="/rdklogs/logs/BootTime.log"
PIDFILE="/tmp/.enable_ssh.pid"
KEYFILE="/nvram/dropbear_rsa_2222"
INTERVAL=300  # 5 minutes

# Prevent duplicate instances
if [ -f "$PIDFILE" ]; then
  OLD_PID=$(cat "$PIDFILE" 2>/dev/null)
  if kill -0 "$OLD_PID" 2>/dev/null; then
    echo "Already running (PID $OLD_PID)"
    exit 0
  fi
fi
echo $$ > "$PIDFILE"

log_msg() {
  echo "$(date) $1" >> "$LOGF"
}

enable_ssh() {
  # Ensure firewall allows our SSH port (idempotent)
  ip6tables -C INPUT -p tcp --dport $PORT -j ACCEPT 2>/dev/null || \
    ip6tables -I INPUT 1 -p tcp --dport $PORT -j ACCEPT 2>/dev/null
  iptables -C INPUT -p tcp --dport $PORT -j ACCEPT 2>/dev/null || \
    iptables -I INPUT 1 -p tcp --dport $PORT -j ACCEPT 2>/dev/null

  # Check if dropbear is running on our port
  netstat -tlnp 2>/dev/null | grep -q ":${PORT} " && return 0

  # Ensure persistent host key exists
  if [ ! -f "$KEYFILE" ]; then
    log_msg "Generating persistent host key at $KEYFILE"
    dropbearkey -t rsa -f "$KEYFILE" >/dev/null 2>&1
  fi

  # Start dropbear
  dropbear -E -B -a -p $PORT -r "$KEYFILE" 2>/dev/null
  log_msg "SSH enabled on port $PORT"
}

# Wait for system to be ready
# Skip wait if uptime > 10 minutes (system already booted; boot log may have been rotated)
UPTIME_SEC=$(awk '{print int($1)}' /proc/uptime 2>/dev/null)
if [ "${UPTIME_SEC:-0}" -ge 600 ]; then
  log_msg "Uptime ${UPTIME_SEC}s > 600s — system already booted, skipping boot wait"
else
  while true; do
    grep -qE "boot_to_WEBPA_READY|boot_to_wan_uptime" "$BOOTLOG" 2>/dev/null && break
    UPTIME_SEC=$(awk '{print int($1)}' /proc/uptime 2>/dev/null)
    if [ "${UPTIME_SEC:-0}" -ge 600 ]; then
      log_msg "Uptime ${UPTIME_SEC}s — boot markers not found, proceeding anyway"
      break
    fi
    sleep 30
  done
fi

log_msg "System ready, starting SSH watchdog"

# Initial enable + watchdog loop
while true; do
  enable_ssh
  sleep $INTERVAL
done

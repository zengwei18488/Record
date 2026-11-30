#!/bin/sh
CONF="/etc/cellular_guard/cellular_env.conf"
BAK="/tmp/cellular_env.conf.bak"
cp -f "$CONF" "$BAK"

cleanup() {
    while iptables -D OUTPUT -o wwan0 -p icmp -j DROP 2>/dev/null; do :; done
    for tty in /dev/4g_at /dev/ttyUSB2 /dev/ttyUSB3; do
        [ -c "$tty" ] && stty -F "$tty" 115200 raw -echo 2>/dev/null && printf 'AT+CFUN=1\r\n' > "$tty" 2>/dev/null && break
    done
    if ! grep -qi "2c7c" /sys/bus/usb/devices/*/idVendor 2>/dev/null; then
        [ -w /sys/devices/platform/misc-adv-gpio/minipcie_reset ] && echo 1 > /sys/devices/platform/misc-adv-gpio/minipcie_reset
    fi
    mv -f "$BAK" "$CONF"
    systemctl restart quectel-watchdog.service
    echo "=== [RESTORED] Production config restored & watchdog restarted ==="
}
trap cleanup EXIT INT TERM

cat << 'FAST' > "$CONF"
PING_INTERVALS="3 4 5 6"
MAX_PING_ERROR_COUNT="2 2 2 2"
PING_INTERVAL_NORMAL=5
STABLE_RESET_TIME=20
STANDBY_POLL_INTERVAL=3
PING_TARGETS="223.5.5.5 114.114.114.114"
MINIPCIE_RESET_NODE="/sys/devices/platform/misc-adv-gpio/minipcie_reset"
MAX_LOG_SIZE=100
FAST

echo "=== [1/3] Running full Stage 1 -> 2 -> 3 -> 4 + Long-Term 12h Action (~235s) ==="
iptables -I OUTPUT -o wwan0 -p icmp -j DROP
systemctl restart quectel-watchdog.service
sleep 235

echo "=== [2/3] Recovering network & testing quectel-CM crash respawn ==="
while iptables -D OUTPUT -o wwan0 -p icmp -j DROP 2>/dev/null; do :; done
sleep 30
kill -9 $(pgrep -x quectel-CM) 2>/dev/null || true
sleep 10

echo "=== [3/3] FULL AUDIT RESULT ==="
journalctl -u quectel-watchdog.service --since "5 minutes ago" --no-pager | grep -E "Stage [1-4]|long-term|Long-term 12h|not running|recovered|resetting gradient"

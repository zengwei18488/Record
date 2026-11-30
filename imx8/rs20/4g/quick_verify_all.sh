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

echo "=== [1/5] Testing Stage 1 -> Stage 2 -> Stage 3 -> Stage 4 Escalation ==="
iptables -I OUTPUT -o wwan0 -p icmp -j DROP
systemctl restart quectel-watchdog.service
sleep 48

echo "=== [2/5] Testing Long-Term State-Aware Actions (STATE=3 SoftReset & STATE=0 RestartCM) ==="
for tty in /dev/4g_at /dev/ttyUSB2 /dev/ttyUSB3; do
    [ -c "$tty" ] && stty -F "$tty" 115200 raw -echo 2>/dev/null && printf 'AT+CFUN=4\r\n' > "$tty" 2>/dev/null && break
done
sleep 25

echo "=== [3/5] Testing Anti-Flapping (Recover < 20s then re-break -> must stay in Long-Term Mode) ==="
while iptables -D OUTPUT -o wwan0 -p icmp -j DROP 2>/dev/null; do :; done
sleep 8
iptables -I OUTPUT -o wwan0 -p icmp -j DROP
sleep 18

echo "=== [4/5] Testing Full Recovery (> 20s stable -> reset to gradient=1) & CM Respawn ==="
while iptables -D OUTPUT -o wwan0 -p icmp -j DROP 2>/dev/null; do :; done
sleep 32
kill -9 $(pgrep -x quectel-CM) 2>/dev/null || true
sleep 8

echo "=== [5/5] AUDIT SUMMARY OF RECENT WATCHDOG LOGS ==="
journalctl -u quectel-watchdog.service --since "3 minutes ago" --no-pager | grep -E "Stage [1-4]|long-term|Long-term 12h|recovered|resetting gradient|not running"

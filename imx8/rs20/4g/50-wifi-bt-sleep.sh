#!/bin/sh

LOG="/var/log/wifi-bt-sleep.log"
MAX_LOG_BYTES=102400

log() {
    echo "$(date '+%F %T') [$1/$2] $*" >> "$LOG"
    SZ=$(wc -c < "$LOG" 2>/dev/null || echo 0)
    [ "$SZ" -gt "$MAX_LOG_BYTES" ] && tail -n 200 "$LOG" > "${LOG}.tmp" && mv -f "${LOG}.tmp" "$LOG"
}

unload_all() {
    log pre "start fast unload"

    # 1. 快速斷開用戶態佔用（嚴格限制 1 秒超時，絕不阻塞休眠）
    if command -v nmcli >/dev/null 2>&1; then
        timeout 1 nmcli device set mlan0 managed no >/dev/null 2>&1 || true
    fi
    pkill -TERM -f "wpa_supplicant.*mlan0" 2>/dev/null || true
    timeout 1 systemctl stop bluetooth.service >/dev/null 2>&1 || true

    # 2. 關閉網口釋放 netdev 引用
    if ip link show mlan0 >/dev/null 2>&1; then
        timeout 1 ip link set mlan0 down >/dev/null 2>&1 || true
    fi

    # 3. 卸載藍牙驅動（限時 1 秒）
    timeout 1 modprobe -r btnxpuart >/dev/null 2>&1 || true

    # 4. 卸載 Wi-Fi 驅動（最多重試 3 次，每次 0.15s，總計 < 1 秒）
    for _try in 1 2 3; do
        timeout 1 modprobe -r sdxxx mlan >/dev/null 2>&1 || true
        lsmod | grep -qiE '^(sdxxx|mlan)\b' || break
        sleep 0.15
    done

    # 5. 最終核查（僅記錄，不阻塞休眠流程）
    REM=$(lsmod | awk '/^(mlan|sdxxx|btnxpuart)\b/ {print $1}' | tr '\n' ' ')
    if [ -n "$REM" ]; then
        log pre "WARN: modules still loaded: $REM"
    else
        log pre "all modules unloaded cleanly"
    fi
}

reload_all() {
    log post "start reload"

    modprobe mlan  >/dev/null 2>&1 || true
    modprobe sdxxx >/dev/null 2>&1 || true

    # 等待 SDIO 韌體載入與 mlan0 註冊（最多 8 秒，就緒即刻退出循環）
    for _i in $(seq 1 16); do
        [ -e /sys/class/net/mlan0 ] && break
        sleep 0.5
    done

    if [ -e /sys/class/net/mlan0 ]; then
        ip link set mlan0 up >/dev/null 2>&1 || true
        if command -v nmcli >/dev/null 2>&1; then
            nmcli device set mlan0 managed yes >/dev/null 2>&1 || true
        fi
        log post "mlan0 ready"
    else
        log post "WARN: mlan0 not appeared within 8s"
    fi

    modprobe btnxpuart >/dev/null 2>&1 || true
    systemctl start --no-block bluetooth.service >/dev/null 2>&1 || true

    log post "done"
}

case "$1" in
    pre)  unload_all ;;
    post) reload_all ;;
    *)    log "$1" "unknown phase, ignore" ;;
esac

exit 0

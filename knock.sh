#!/usr/bin/env bash
#=============================================================================
# ARL Port Knocking Client (Linux)
# 用法:
#   ./knock.sh open              # 开门
#   ./knock.sh close             # 关门
#   ./knock.sh open 1.2.3.4      # 指定服务器
#
# 修改下方 SERVER 和 PORTS 以匹配你的配置
#=============================================================================

set -e

# ---- 配置 ----
SERVER="${2:-YOUR_SERVER_IP}"
OPEN_PORTS=(8 4 5003)
CLOSE_PORTS=(80 40 50030)

# ---- 逻辑 ----
MODE="${1:-open}"

if [[ "$MODE" == "close" ]]; then
    SEQ=("${CLOSE_PORTS[@]}")
    ACTION="CLOSE"
elif [[ "$MODE" == "open" ]]; then
    SEQ=("${OPEN_PORTS[@]}")
    ACTION="OPEN"
else
    echo "用法: $0 <open|close> [server_ip]"
    exit 1
fi

echo "[$ACTION] Knocking $SERVER ..."

knock_port() {
    local host="$1" port="$2"
    timeout 2 bash -c "echo >/dev/tcp/$host/$port" 2>/dev/null && return 0
    command -v nc &>/dev/null && nc -z -w 2 "$host" "$port" 2>/dev/null && return 0
    command -v python3 &>/dev/null && python3 -c "
import socket
s=socket.socket();s.settimeout(2)
try:s.connect(('$host',$port));s.close()
except:pass
" 2>/dev/null && return 0
    return 1
}

for port in "${SEQ[@]}"; do
    for retry in $(seq 1 3); do
        if knock_port "$SERVER" "$port"; then
            echo "  port $port OK"
            break
        else
            [[ $retry -lt 3 ]] && echo "  port $port timeout, retry $retry/3..." && sleep 0.5 || echo "  port $port FAILED"
        fi
    done
    sleep 1.5
done

echo "[$ACTION] Done!"

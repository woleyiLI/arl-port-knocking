#!/bin/bash
#=============================================================================
# ARL Port Knocking Setup Script
# GitHub: https://github.com/<username>/<repo>
#
# 功能: 在运行 ARL (资产灯塔) Docker 容器的服务器上配置 iptables 端口敲门
# 原理: 使用 iptables recent 模块实现内核级敲门，替代 knockd
#       兼容 Docker DNAT + docker-proxy 双路径
#
# 用法:
#   chmod +x arl-port-knock-setup.sh
#   sudo ./arl-port-knock-setup.sh           # 安装/更新规则
#   sudo ./arl-port-knock-setup.sh --force   # 强制重新安装
#   sudo ./arl-port-knock-setup.sh --status  # 查看当前状态
#   sudo ./arl-port-knock-setup.sh --help    # 显示帮助
#=============================================================================

set -euo pipefail

# ---- 配置 (根据需要修改) ----
ARL_PORT=5003
OPEN_SEQ=(8 4 "${ARL_PORT}")
CLOSE_SEQ=(80 40 50030)
SEQ_TIMEOUT=10

# ---- 颜色 ----
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()  { echo -e "${GREEN}[+]${NC} $*"; }
warn()  { echo -e "${YELLOW}[!]${NC} $*"; }
error() { echo -e "${RED}[-]${NC} $*" >&2; }
header(){ echo -e "\n${BLUE}=== $* ===${NC}"; }

# ---- 权限检查 ----
require_root() {
    if [[ $EUID -ne 0 ]]; then
        error "请用 root 或 sudo 运行此脚本"
        exit 1
    fi
}

# ---- 检查 ARL Docker 环境 ----
check_arl() {
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -q 'arl'; then
        info "检测到 ARL Docker 容器正在运行"
        return 0
    fi
    warn "未检测到运行中的 ARL Docker 容器，脚本仍可运行但端口敲门可能无效"
    return 0
}

# ---- 清理旧 knockd ----
cleanup_knockd() {
    header "清理 knockd"
    if systemctl is-active --quiet knockd 2>/dev/null; then
        systemctl stop knockd
        info "已停止 knockd 服务"
    fi
    if systemctl is-enabled --quiet knockd 2>/dev/null; then
        systemctl disable knockd
        info "已禁用 knockd 开机自启"
    fi
    if pgrep -x knockd &>/dev/null; then
        pkill -9 knockd
        info "已终止 knockd 进程"
    fi
    info "knockd 清理完成"
}

# ---- 安装 iptables-persistent ----
install_persistent() {
    header "检查 iptables 持久化工具"
    if command -v dpkg &>/dev/null; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y iptables-persistent &>/dev/null && \
            info "iptables-persistent 已安装" || \
            warn "请手动安装: apt-get install iptables-persistent"
    elif command -v yum &>/dev/null; then
        yum install -y iptables-services &>/dev/null && \
            info "iptables-services 已安装" || \
            warn "请手动安装: yum install iptables-services"
    else
        warn "请手动安装 iptables 持久化工具"
    fi
}

# ---- 清除现有规则 ----
flush_rules() {
    header "清除现有敲门规则"

    # 清除 DOCKER-USER
    if iptables -L DOCKER-USER &>/dev/null; then
        while iptables -L DOCKER-USER | grep -q "dpt:${ARL_PORT}"; do
            iptables -D DOCKER-USER -p tcp --dport "${ARL_PORT}" -j DROP 2>/dev/null || break
        done
        for name in ALLOWED S2; do
            while iptables -L DOCKER-USER | grep -q "name: ${name}"; do
                local num
                num=$(iptables -L DOCKER-USER --line-numbers | grep "name: ${name}" | head -1 | awk '{print $1}')
                [[ -n "$num" ]] && iptables -D DOCKER-USER "$num" 2>/dev/null || break
            done
        done
    fi

    # 清除 INPUT
    for name in S1 S2 C1 C2 ALLOWED; do
        while iptables -L INPUT --line-numbers | grep -q "name: ${name}"; do
            local num
            num=$(iptables -L INPUT --line-numbers | grep "name: ${name}" | head -1 | awk '{print $1}')
            [[ -n "$num" ]] && iptables -D INPUT "$num" 2>/dev/null || break
        done
    done

    # 清除 xt_recent
    for f in /proc/net/xt_recent/{S1,S2,C1,C2,ALLOWED}; do
        echo clear > "$f" 2>/dev/null || true
    done

    info "旧规则已清除"
}

# ---- 安装敲门规则 ----
install_rules() {
    header "安装端口敲门规则"

    info "配置 INPUT 链 (敲门序列端口) ..."

    # 开门阶段1: 端口 OPEN_SEQ[0] SYN → S1
    iptables -I INPUT 1 -p tcp --dport "${OPEN_SEQ[0]}" --syn \
        -m recent --name S1 --set -j DROP 2>/dev/null || \
    iptables -I INPUT 1 -p tcp --dport "${OPEN_SEQ[0]}" --syn \
        -m recent --name S1 --set

    # 开门阶段2: 端口 OPEN_SEQ[1] SYN → S1? → S2
    iptables -I INPUT 2 -p tcp --dport "${OPEN_SEQ[1]}" --syn \
        -m recent --rcheck --seconds "${SEQ_TIMEOUT}" --name S1 \
        -m recent --name S2 --set -j DROP 2>/dev/null || \
    iptables -I INPUT 2 -p tcp --dport "${OPEN_SEQ[1]}" --syn \
        -m recent --rcheck --seconds "${SEQ_TIMEOUT}" --name S1 \
        -m recent --name S2 --set

    # 关门阶段1: CLOSE_SEQ[0] SYN → C1
    iptables -I INPUT 3 -p tcp --dport "${CLOSE_SEQ[0]}" --syn \
        -m recent --name C1 --set -j DROP 2>/dev/null || \
    iptables -I INPUT 3 -p tcp --dport "${CLOSE_SEQ[0]}" --syn \
        -m recent --name C1 --set

    # 关门阶段2: CLOSE_SEQ[1] SYN → C1? → C2
    iptables -I INPUT 4 -p tcp --dport "${CLOSE_SEQ[1]}" --syn \
        -m recent --rcheck --seconds "${SEQ_TIMEOUT}" --name C1 \
        -m recent --name C2 --set -j DROP 2>/dev/null || \
    iptables -I INPUT 4 -p tcp --dport "${CLOSE_SEQ[1]}" --syn \
        -m recent --rcheck --seconds "${SEQ_TIMEOUT}" --name C1 \
        -m recent --name C2 --set

    # 关门阶段3: CLOSE_SEQ[2] SYN → C2? → 移除 ALLOWED
    iptables -I INPUT 5 -p tcp --dport "${CLOSE_SEQ[2]}" --syn \
        -m recent --rcheck --seconds "${SEQ_TIMEOUT}" --name C2 \
        -m recent --name ALLOWED --remove -j DROP 2>/dev/null || \
    iptables -I INPUT 5 -p tcp --dport "${CLOSE_SEQ[2]}" --syn \
        -m recent --rcheck --seconds "${SEQ_TIMEOUT}" --name C2 \
        -m recent --name ALLOWED --remove

    # 白名单放行 (docker-proxy 路径)
    iptables -I INPUT 6 -p tcp --dport "${ARL_PORT}" \
        -m recent --rcheck --name ALLOWED -j ACCEPT

    # 默认拒绝 (安全网)
    iptables -I INPUT 7 -p tcp --dport "${ARL_PORT}" -j DROP

    info "INPUT 链配置完成"

    # ===== DOCKER-USER 链 =====
    info "配置 DOCKER-USER 链 (目标端口, Docker DNAT 路径) ..."

    iptables -N DOCKER-USER 2>/dev/null || true

    iptables -I DOCKER-USER 1 -p tcp --dport "${ARL_PORT}" \
        -m recent --rcheck --name ALLOWED -j ACCEPT

    iptables -I DOCKER-USER 2 -p tcp --dport "${ARL_PORT}" --syn \
        -m recent --rcheck --seconds "${SEQ_TIMEOUT}" --name S2 \
        -m recent --name ALLOWED --set -j ACCEPT

    iptables -A DOCKER-USER -p tcp --dport "${ARL_PORT}" -j DROP

    info "DOCKER-USER 链配置完成"
}

# ---- 持久化规则 ----
save_rules() {
    header "持久化 iptables 规则"
    install_persistent

    if [[ -d /etc/iptables ]]; then
        iptables-save > /etc/iptables/rules.v4 && \
            info "规则已保存到 /etc/iptables/rules.v4" || error "保存失败"
    elif command -v yum &>/dev/null; then
        iptables-save > /etc/sysconfig/iptables && \
            info "规则已保存到 /etc/sysconfig/iptables" || error "保存失败"
    else
        warn "请手动保存: iptables-save > /etc/iptables/rules.v4"
    fi
}

# ---- 显示状态 ----
show_status() {
    header "端口敲门状态"

    echo ""
    echo "=== INPUT 链 ==="
    iptables -L INPUT -n -v --line-numbers 2>/dev/null | \
        grep -E "(dpt:(${OPEN_SEQ[0]}|${OPEN_SEQ[1]}|${CLOSE_SEQ[0]}|${CLOSE_SEQ[1]}|${ARL_PORT}|${CLOSE_SEQ[2]})|Chain)" || \
        echo "  无相关规则"

    echo ""
    echo "=== DOCKER-USER 链 ==="
    iptables -L DOCKER-USER -n -v --line-numbers 2>/dev/null | \
        grep -E "(dpt:${ARL_PORT}|Chain)" || echo "  无相关规则"

    echo ""
    echo "=== 状态列表 ==="
    for name in ALLOWED S1 S2 C1 C2; do
        local label
        case "$name" in
            ALLOWED) label="白名单 (已授权)";;
            S1)      label="开门阶段1";;
            S2)      label="开门阶段2";;
            C1)      label="关门阶段1";;
            C2)      label="关门阶段2";;
        esac
        local content=""
        [[ -f "/proc/net/xt_recent/${name}" ]] && content=$(cat "/proc/net/xt_recent/${name}" 2>/dev/null)
        if [[ -n "$content" ]]; then
            echo "  ${label}: ${content}"
        else
            echo "  ${label}: (空)"
        fi
    done

    echo ""
    echo "=== Docker ==="
    docker ps --format '{{.Names}} {{.Status}} {{.Ports}}' 2>/dev/null | grep -i arl || echo "  未检测到 ARL 容器"

    echo ""
    echo "=== knockd ==="
    systemctl is-active knockd 2>/dev/null && echo "  运行中 (建议停用)" || echo "  未运行"
}

# ---- 帮助 ----
show_help() {
    cat << 'EOF'
ARL Port Knocking Setup Script
===============================

用法:
  sudo ./arl-port-knock-setup.sh          安装/更新规则
  sudo ./arl-port-knock-setup.sh --force  强制重新安装
  sudo ./arl-port-knock-setup.sh --status 查看状态
  sudo ./arl-port-knock-setup.sh --help   帮助

原理:
  使用 iptables recent 模块在内核层面实现端口敲门。
  knockd (libpcap) 与 Docker DNAT 存在兼容性问题，本方案直接规避。
  敲门端口走 INPUT 链，目标端口经 Docker DNAT 走 FORWARD/DOCKER-USER 链。

配置:
  编辑脚本顶部变量即可自定义端口序列:
    ARL_PORT=5003    # 目标端口
    OPEN_SEQ=(8 4)   # 开门序列前两个端口 (第三个自动使用 ARL_PORT)
    CLOSE_SEQ=(80 40 50030)  # 关门序列
    SEQ_TIMEOUT=10   # 序列超时 (秒)

客户端:
  Linux:   ./knock.sh open
  Windows: .\knock.ps1 open
  Python:  python3 arl-knock.py open
EOF
}

# ---- 主流程 ----
main() {
    case "${1:-install}" in
        --help|-h|help)    show_help; exit 0 ;;
        --status|-s|status) require_root; show_status; exit 0 ;;
        --force|-f|force)  require_root; check_arl; cleanup_knockd; flush_rules; install_rules; save_rules ;;
        *)                 require_root; check_arl; cleanup_knockd; install_rules; save_rules ;;
    esac

    header "安装完成"
    info "端口敲门已生效。客户端使用:"
    echo "  Linux:   ./knock.sh open"
    echo "  Windows: .\\knock.ps1 open"
    echo "  Python:  python3 arl-knock.py open"
}

main "$@"

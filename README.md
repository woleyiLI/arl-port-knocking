# ARL Port Knocking

为 [ARL (资产灯塔)](https://github.com/TophantTechnology/ARL) Docker 部署设计的 iptables 端口敲门方案。

## 为什么不用 knockd？

knockd 使用 libpcap 抓包，在 Docker DNAT 环境下无法可靠检测目标端口的 SYN 包。本方案直接使用 iptables `recent` 模块在内核层面实现敲门，与 Docker 网络栈完全兼容。

## 快速开始

### 1. 服务器端安装

```bash
git clone https://github.com/<username>/<repo>
cd <repo>
sudo chmod +x arl-port-knock-setup.sh
sudo ./arl-port-knock-setup.sh
```

如需自定义端口序列，编辑脚本顶部配置：

```bash
ARL_PORT=5003           # 目标端口
OPEN_SEQ=(8 4)          # 开门前两个端口 (第三个自动=目标端口)
CLOSE_SEQ=(80 40 50030) # 关门序列
SEQ_TIMEOUT=10          # 超时秒数
```

### 2. 客户端配置

编辑对应客户端脚本顶部的服务器 IP 和端口：

**Linux (`knock.sh`):**

```bash
SERVER="${2:-YOUR_SERVER_IP}"
OPEN_PORTS=(8 4 5003)
CLOSE_PORTS=(80 40 50030)
```

**Windows (`knock.ps1`):**

```powershell
$Server = "YOUR_SERVER_IP"
$OpenPorts  = @(8, 4, 5003)
$ClosePorts = @(80, 40, 50030)
```

**Python (`arl-knock.py`):**

```python
DEFAULT_SERVER = "YOUR_SERVER_IP"
DEFAULT_PORT = 5003
```

### 3. 使用

```bash
# Linux
./knock.sh open          # 开门
./knock.sh close         # 关门

# Windows PowerShell
.\knock.ps1 open         # 开门
.\knock.ps1 close        # 关门

# Python (跨平台)
python3 arl-knock.py open
python3 arl-knock.py close
```

## 敲门序列 (默认)

| 操作 | 序列 | 超时 |
|------|------|------|
| 开门 | `8` → `4` → `5003` | 10 秒 |
| 关门 | `80` → `40` → `50030` | 10 秒 |

## 原理

```
客户端                     服务器
  │                           │
  │── SYN knock_port1 ───────→ INPUT → recent --set S1
  │←── RST                     │
  │                           │
  │── SYN knock_port2 ───────→ INPUT → S1? ✓ → recent --set S2
  │←── RST                     │
  │                           │
  │── SYN target_port ───────→ PREROUTING (Docker DNAT)
  │                             │
  │                        FORWARD → DOCKER-USER
  │                             ├─ S2? ✓ → ALLOWED --set → ACCEPT
  │                             └─ IP ∈ ALLOWED? ✓ → ACCEPT
  │                           │
  │←── SYN-ACK ────────────── 连接建立
```

## 文件说明

| 文件 | 说明 |
|------|------|
| `arl-port-knock-setup.sh` | 服务器端一键配置脚本 |
| `knock.sh` | Linux 客户端 (bash, 无依赖) |
| `knock.ps1` | Windows 客户端 (PowerShell, 系统自带) |
| `arl-knock.py` | 跨平台 Python 客户端 |
| `README.md` | 本文件 |

## 管理命令

```bash
# 查看状态
sudo ./arl-port-knock-setup.sh --status

# 手动添加/移除白名单
echo "+1.2.3.4" | sudo tee /proc/net/xt_recent/ALLOWED
echo "-1.2.3.4" | sudo tee /proc/net/xt_recent/ALLOWED

# 清空白名单 (紧急锁定)
echo clear | sudo tee /proc/net/xt_recent/ALLOWED
echo clear | sudo tee /proc/net/xt_recent/S1
echo clear | sudo tee /proc/net/xt_recent/S2
```

## 系统要求

- **服务器**: Linux (Ubuntu 20.04+, Debian 10+, CentOS 7+) + Docker + iptables
- **客户端**: 任意 (无需 root)

## 许可证

MIT

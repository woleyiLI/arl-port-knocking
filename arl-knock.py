#!/usr/bin/env python3
"""
ARL Port Knocking Client (跨平台 Python 版本)
用法:
  python3 arl-knock.py open                 # 开门
  python3 arl-knock.py close                # 关门
  python3 arl-knock.py open -s 1.2.3.4      # 指定服务器
  python3 arl-knock.py close -p 8443        # 指定目标端口

修改下方 DEFAULT_SERVER / DEFAULT_PORT / OPEN_SEQ / CLOSE_SEQ 以匹配你的配置。
"""

import socket
import sys
import time
import argparse

# ---- 配置 ----
DEFAULT_SERVER = "YOUR_SERVER_IP"
DEFAULT_PORT = 5003
OPEN_SEQ = [8, 4, None]    # None 会被替换为 DEFAULT_PORT
CLOSE_SEQ = [80, 40, None]  # None 会被替换为 DEFAULT_PORT+30

RETRY_MAX = 3
TIMEOUT = 3
RETRY_DELAY = 0.5
INTER_PORT_DELAY = 1.5


def knock(server: str, target_port: int, mode: str) -> bool:
    seq = CLOSE_SEQ.copy() if mode == "close" else OPEN_SEQ.copy()
    close_port = target_port + 30 if mode == "close" else target_port
    seq[2] = close_port if mode == "close" else target_port

    action = "CLOSE" if mode == "close" else "OPEN"
    print(f"[{action}] Knocking {server}:{target_port} ...")

    success = True
    for port in seq:
        ok = False
        for retry in range(RETRY_MAX):
            try:
                s = socket.socket()
                s.settimeout(TIMEOUT)
                s.connect((server, port))
                s.close()
                ok = True
                break
            except socket.timeout:
                if retry < RETRY_MAX - 1:
                    print(f"  port {port} timeout, retry {retry + 1}/{RETRY_MAX}...")
                    time.sleep(RETRY_DELAY)
            except (ConnectionRefusedError, OSError):
                ok = True
                break
        if ok:
            print(f"  port {port} OK")
        else:
            print(f"  port {port} FAILED")
            success = False
        time.sleep(INTER_PORT_DELAY)

    if success:
        print(f"[{action}] Done!")
    else:
        print(f"[{action}] Some ports failed, sequence may be incomplete")
    return success


def main():
    parser = argparse.ArgumentParser(description="ARL Port Knocking Client")
    parser.add_argument("mode", nargs="?", default="open", choices=["open", "close"],
                        help="操作模式: open=开门, close=关门")
    parser.add_argument("-s", "--server", default=DEFAULT_SERVER, help="服务器 IP")
    parser.add_argument("-p", "--port", type=int, default=DEFAULT_PORT, help="目标端口")
    args = parser.parse_args()

    success = knock(args.server, args.port, args.mode)
    sys.exit(0 if success else 1)


if __name__ == "__main__":
    main()

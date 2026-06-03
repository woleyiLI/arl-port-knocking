<#
.NOTES
    ARL Port Knocking Client (Windows PowerShell)
    用法:
      .\knock.ps1                    # 开门 (默认)
      .\knock.ps1 open               # 开门
      .\knock.ps1 close              # 关门
      .\knock.ps1 open 1.2.3.4       # 指定服务器

    修改下方 $Server 和端口序列以匹配你的配置
#>

param(
    [ValidateSet("open", "close")]
    [string]$Mode = "open",

    [string]$Server = "YOUR_SERVER_IP"
)

# ---- 配置 ----
$OpenPorts  = @(8, 4, 5003)
$ClosePorts = @(80, 40, 50030)

# ---- 逻辑 ----
if ($Mode -eq "close") {
    $seq = $ClosePorts
    $action = "CLOSE"
} else {
    $seq = $OpenPorts
    $action = "OPEN"
}

Write-Host "[$action] Knocking $Server ..."

foreach ($port in $seq) {
    $ok = $false
    for ($retry = 1; $retry -le 3; $retry++) {
        try {
            $tcp = New-Object System.Net.Sockets.TcpClient
            $tcp.SendTimeout = 3000
            $tcp.ReceiveTimeout = 3000
            $result = $tcp.BeginConnect($Server, $port, $null, $null)
            if ($result.AsyncWaitHandle.WaitOne(3000)) {
                $tcp.EndConnect($result)
                $tcp.Close()
                $ok = $true
                break
            }
            $tcp.Close()
        } catch {
            $ok = $true
            break
        }
        if ($retry -lt 3) {
            Write-Host "  port $port timeout, retry $retry/3..."
            Start-Sleep -Milliseconds 500
        }
    }
    if ($ok) { Write-Host "  port $port OK" }
    else     { Write-Host "  port $port FAILED" }
    Start-Sleep -Seconds 1.5
}

Write-Host "[$action] Done!"

param(
    [switch]$CheckGoogle
)

$XrayDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$MetaPath  = Join-Path $XrayDir "proxy-meta.json"
$ProxyHost = "127.0.0.1"
$ProxyPort = 7890
$TaskName  = "Xray-Antigravity-Proxy"

if (Test-Path $MetaPath) {
    try {
        $meta = Get-Content $MetaPath -Raw | ConvertFrom-Json
        if ($meta.HttpPort) { $ProxyPort = [int]$meta.HttpPort }
        if ($meta.TaskName) { $TaskName  = [string]$meta.TaskName }
    } catch {}
}

$XrayExe = Join-Path $XrayDir "xray.exe"
$Config  = Join-Path $XrayDir "config.json"

function Test-ProxyPort {
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $iar = $tcp.BeginConnect($ProxyHost, $ProxyPort, $null, $null)
        $ok  = $iar.AsyncWaitHandle.WaitOne(300, $false)
        if ($ok) { $tcp.EndConnect($iar) }
        $tcp.Close()
        return $ok
    } catch {
        return $false
    }
}

# 1. Ensure local proxy port is listening
if (-not (Test-ProxyPort)) {
    Write-Host "[Proxy] $ProxyHost`:$ProxyPort is not listening, starting Xray..." -ForegroundColor Yellow
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) {
        Start-ScheduledTask -TaskName $TaskName
    } else {
        if (-not (Test-Path $XrayExe)) {
            Write-Error "[Proxy] xray.exe not found at $XrayExe"
            exit 1
        }
        Start-Process -FilePath $XrayExe -ArgumentList "-c `"$Config`"" -WorkingDirectory $XrayDir -WindowStyle Hidden
    }

    $ready = $false
    for ($i = 0; $i -lt 15; $i++) {
        Start-Sleep -Milliseconds 300
        if (Test-ProxyPort) { $ready = $true; break }
    }
    if (-not $ready) {
        Write-Error "[Proxy] Xray failed to start; $ProxyHost`:$ProxyPort is still unreachable."
        exit 1
    }
    Write-Host "[Proxy] Xray is ready on $ProxyHost`:$ProxyPort." -ForegroundColor Green
}

# 2. Ensure WinINET system proxy points to 127.0.0.1:<HttpPort>
$regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
$cur = Get-ItemProperty $regPath
if ($cur.ProxyEnable -ne 1 -or $cur.ProxyServer -ne "$ProxyHost`:$ProxyPort") {
    Write-Host "[Proxy] Fixing WinINET system proxy -> $ProxyHost`:$ProxyPort" -ForegroundColor Yellow
    Set-ItemProperty -Path $regPath -Name ProxyEnable -Value 1
    Set-ItemProperty -Path $regPath -Name ProxyServer -Value "$ProxyHost`:$ProxyPort"
}

# 3. Optional fast Google endpoint probe (20s: via a residential chain at peak hours this probe measured up to 7s+)
if ($CheckGoogle) {
    $code = & curl.exe -k -s -m 20 -o NUL -w "%{http_code}" -x "http://$ProxyHost`:$ProxyPort" https://daily-cloudcode-pa.googleapis.com
    if ($code -notin @("200", "401", "403", "404")) {
        Write-Warning "[Proxy] Proxy port is open, but Google endpoint probe failed (HTTP $code)."
        exit 2
    }
}
exit 0

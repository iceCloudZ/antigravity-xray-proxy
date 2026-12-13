$XrayDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$MetaPath  = Join-Path $XrayDir "proxy-meta.json"
$ProxyPort = 7890
if (Test-Path $MetaPath) {
    try {
        $meta = Get-Content $MetaPath -Raw | ConvertFrom-Json
        if ($meta.HttpPort) { $ProxyPort = [int]$meta.HttpPort }
    } catch {}
}

& (Join-Path $XrayDir "ensure-proxy.ps1") -CheckGoogle
if ($LASTEXITCODE -ne 0) {
    Add-Type -AssemblyName PresentationFramework
    [System.Windows.MessageBox]::Show(
        "Proxy pre-flight check failed (exit=$LASTEXITCODE). Please verify Xray and your node before launching Antigravity.",
        "Antigravity Proxy Check",
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Warning
    ) | Out-Null
    exit 1
}

# Process-scoped double insurance for Go language_server.exe & sidecars (does not pollute global env)
$env:HTTP_PROXY  = "http://127.0.0.1:$ProxyPort"
$env:HTTPS_PROXY = "http://127.0.0.1:$ProxyPort"
$env:NO_PROXY    = "localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"

$agyExe = Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe"
if (-not (Test-Path $agyExe)) {
    Add-Type -AssemblyName PresentationFramework
    [System.Windows.MessageBox]::Show(
        "Antigravity.exe not found at: $agyExe",
        "Antigravity Launcher",
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Error
    ) | Out-Null
    exit 1
}
Start-Process -FilePath $agyExe
param(
    [string]$EnvFile = "",
    [string]$ServerAddress = "",
    [int]$ServerPort = 443,
    [string]$VlessUuid = "",
    [string]$RealityPublicKey = "",
    [string]$RealityShortId = "",
    [string]$RealityServerName = "www.tesla.com",
    [string]$RealityFingerprint = "chrome",
    [string]$RealitySpiderX = "/",
    [string]$ExpectedEgressIp = "",
    [int]$HttpPort = 7890,
    [int]$SocksPort = 1080,
    [switch]$Residential,
    [switch]$ResidentialGoogle,
    [int]$ResidentialUpstreamPort = 1080,
    [int]$ResidentialSocksPort = 1085,
    [int]$ResidentialHttpPort = 7891,
    [string]$LogLevel = "warning",
    [string]$TaskName = "Xray-Antigravity-Proxy",
    [string]$InstallDir = "",
    [switch]$SkipDownload,
    [switch]$SkipTask,
    [switch]$SkipShortcut,
    [switch]$SkipProfile,
    [switch]$SkipSelfTest
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot

# 1. Load optional .env file (CLI params take precedence over .env)
if (-not $EnvFile -and (Test-Path (Join-Path $RepoRoot ".env"))) {
    $EnvFile = Join-Path $RepoRoot ".env"
}
$envMap = @{}
if ($EnvFile -and (Test-Path $EnvFile)) {
    foreach ($line in Get-Content $EnvFile) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith("#")) { continue }
        $idx = $t.IndexOf("=")
        if ($idx -gt 0) {
            $k = $t.Substring(0, $idx).Trim()
            $v = $t.Substring($idx + 1).Trim().Trim('"').Trim("'")
            $envMap[$k] = $v
        }
    }
}

function Resolve-Val([string]$Current, [string]$Key, [string]$Default = "") {
    if ($Current) { return $Current }
    if ($envMap.ContainsKey($Key) -and $envMap[$Key]) { return $envMap[$Key] }
    return $Default
}

$ServerAddress      = Resolve-Val $ServerAddress      "SERVER_ADDRESS"
$VlessUuid          = Resolve-Val $VlessUuid          "VLESS_UUID"
$RealityPublicKey   = Resolve-Val $RealityPublicKey   "REALITY_PUBLIC_KEY"
$RealityShortId     = Resolve-Val $RealityShortId     "REALITY_SHORT_ID"
$RealityServerName  = Resolve-Val $RealityServerName  "REALITY_SERVER_NAME" "www.tesla.com"
$RealityFingerprint = Resolve-Val $RealityFingerprint "REALITY_FINGERPRINT" "chrome"
$RealitySpiderX     = Resolve-Val $RealitySpiderX     "REALITY_SPIDER_X"    "/"
$ExpectedEgressIp   = Resolve-Val $ExpectedEgressIp   "EXPECTED_EGRESS_IP"
$LogLevel           = Resolve-Val $LogLevel           "LOG_LEVEL"           "warning"
$TaskName           = Resolve-Val $TaskName           "TASK_NAME"           "Xray-Antigravity-Proxy"
$InstallDir         = Resolve-Val $InstallDir         "INSTALL_DIR"         (Join-Path $env:USERPROFILE "xray")

if (-not $PSBoundParameters.ContainsKey("ServerPort") -and $envMap["SERVER_PORT"]) { $ServerPort = [int]$envMap["SERVER_PORT"] }
if (-not $PSBoundParameters.ContainsKey("HttpPort")   -and $envMap["HTTP_PORT"])   { $HttpPort   = [int]$envMap["HTTP_PORT"] }
if (-not $PSBoundParameters.ContainsKey("SocksPort")  -and $envMap["SOCKS_PORT"])  { $SocksPort  = [int]$envMap["SOCKS_PORT"] }
if (-not $PSBoundParameters.ContainsKey("ResidentialUpstreamPort") -and $envMap["RESIDENTIAL_UPSTREAM_PORT"]) { $ResidentialUpstreamPort = [int]$envMap["RESIDENTIAL_UPSTREAM_PORT"] }
if (-not $PSBoundParameters.ContainsKey("ResidentialSocksPort")    -and $envMap["RESIDENTIAL_SOCKS_PORT"])    { $ResidentialSocksPort    = [int]$envMap["RESIDENTIAL_SOCKS_PORT"] }
if (-not $PSBoundParameters.ContainsKey("ResidentialHttpPort")     -and $envMap["RESIDENTIAL_HTTP_PORT"])     { $ResidentialHttpPort     = [int]$envMap["RESIDENTIAL_HTTP_PORT"] }
if (-not $PSBoundParameters.ContainsKey("Residential") -and $envMap["RESIDENTIAL"] -in @("1", "true", "yes")) { $Residential = $true }
if (-not $PSBoundParameters.ContainsKey("ResidentialGoogle") -and $envMap["RESIDENTIAL_GOOGLE"] -in @("1", "true", "yes")) { $ResidentialGoogle = $true }
if ($ResidentialGoogle) { $Residential = $true }   # routing Google via the residential exit depends on the resi outbound
$resiGoogleOutbound = if ($ResidentialGoogle) { "resi" } else { "proxy" }

foreach ($req in @(
    @{ Name = "ServerAddress / SERVER_ADDRESS"; Value = $ServerAddress },
    @{ Name = "VlessUuid / VLESS_UUID"; Value = $VlessUuid },
    @{ Name = "RealityPublicKey / REALITY_PUBLIC_KEY"; Value = $RealityPublicKey },
    @{ Name = "RealityShortId / REALITY_SHORT_ID"; Value = $RealityShortId }
)) {
    if (-not $req.Value) {
        throw "Missing required parameter: $($req.Name). Pass via CLI flags or .env file."
    }
}

# 2. Prepare InstallDir and get xray.exe: existing -> bundled zip -> GitHub Releases
if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}
$XrayExe = Join-Path $InstallDir "xray.exe"

# vendor\ carries a pinned official Xray release for networks where GitHub Releases downloads
# fail. It is used only when vendor\SHA256SUMS matches, and only when xray.exe is missing.
$BundledZip = Join-Path $RepoRoot "vendor\Xray-windows-64.zip"
function Install-BundledXray {
    $sums = Join-Path $RepoRoot "vendor\SHA256SUMS"
    if (-not (Test-Path $sums)) { throw "Bundled Xray zip has no vendor\SHA256SUMS; refusing to use it." }
    $line = Get-Content $sums | Where-Object { $_ -match 'Xray-windows-64\.zip\s*$' } | Select-Object -First 1
    if (-not $line) { throw "vendor\SHA256SUMS has no entry for Xray-windows-64.zip" }
    $expected = (@($line -split '\s+' | Where-Object { $_ })[0]).ToLower()
    $actual = (Get-FileHash $BundledZip -Algorithm SHA256).Hash.ToLower()
    if ($actual -ne $expected) { throw "Bundled Xray zip hash mismatch: expected $expected, got $actual" }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($BundledZip)
    try {
        $entry = $archive.GetEntry("xray.exe")
        if (-not $entry) { throw "xray.exe is missing from the bundled zip" }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $XrayExe, $true)
        $license = $archive.GetEntry("LICENSE")
        if ($license) {
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($license, (Join-Path $InstallDir "XRAY-LICENSE.txt"), $true)
        }
    } finally {
        $archive.Dispose()
    }
}

if (-not (Test-Path $XrayExe) -and (Test-Path $BundledZip)) {
    Write-Host "[1/6] Extracting bundled Xray (vendor\Xray-windows-64.zip)..." -ForegroundColor Cyan
    Install-BundledXray
    Write-Host "      SHA256 matches vendor\SHA256SUMS" -ForegroundColor Green
    Write-Host "      Installed Xray to $XrayExe" -ForegroundColor Green
} elseif (-not (Test-Path $XrayExe) -and -not $SkipDownload) {
    Write-Host "[1/6] Downloading latest Xray-windows-64.zip from GitHub Releases..." -ForegroundColor Cyan
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/XTLS/Xray-core/releases/latest" -Headers @{ "User-Agent" = "antigravity-xray-proxy" }
    $asset = $release.assets | Where-Object { $_.name -eq "Xray-windows-64.zip" } | Select-Object -First 1
    if (-not $asset) { throw "Could not locate Xray-windows-64.zip in latest Xray-core release." }
    $zipPath = Join-Path $InstallDir "Xray-windows-64.zip"
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath
    Expand-Archive -Path $zipPath -DestinationPath $InstallDir -Force
    Remove-Item $zipPath -Force
    Write-Host "      Installed Xray to $XrayExe" -ForegroundColor Green
} elseif (-not (Test-Path $XrayExe)) {
    throw "xray.exe not found at $XrayExe and -SkipDownload was specified."
} else {
    Write-Host "[1/6] Found existing $XrayExe" -ForegroundColor Green
}

# 3. Render config.template.json -> InstallDir\config.json and validate
Write-Host "[2/6] Rendering config.json..." -ForegroundColor Cyan
$tplFile = if ($Residential) { "config.residential.template.json" } else { "config.template.json" }
$tpl = Get-Content (Join-Path $RepoRoot $tplFile) -Raw
$rendered = $tpl `
    -replace '\{\{LOG_LEVEL\}\}',           $LogLevel `
    -replace '\{\{HTTP_PORT\}\}',           $HttpPort `
    -replace '\{\{SOCKS_PORT\}\}',          $SocksPort `
    -replace '\{\{SERVER_ADDRESS\}\}',      $ServerAddress `
    -replace '\{\{SERVER_PORT\}\}',         $ServerPort `
    -replace '\{\{VLESS_UUID\}\}',          $VlessUuid `
    -replace '\{\{REALITY_SERVER_NAME\}\}', $RealityServerName `
    -replace '\{\{REALITY_FINGERPRINT\}\}', $RealityFingerprint `
    -replace '\{\{REALITY_PUBLIC_KEY\}\}',  $RealityPublicKey `
    -replace '\{\{REALITY_SHORT_ID\}\}',    $RealityShortId `
    -replace '\{\{REALITY_SPIDER_X\}\}',    $RealitySpiderX `
    -replace '\{\{RESI_UPSTREAM_PORT\}\}',  $ResidentialUpstreamPort `
    -replace '\{\{RESI_SOCKS_PORT\}\}',     $ResidentialSocksPort `
    -replace '\{\{RESI_HTTP_PORT\}\}',      $ResidentialHttpPort `
    -replace '\{\{RESI_GOOGLE_OUTBOUND\}\}', $resiGoogleOutbound

$ConfigPath = Join-Path $InstallDir "config.json"
if (Test-Path $ConfigPath) {
    Copy-Item $ConfigPath "$ConfigPath.bak" -Force
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$utf8Bom   = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($ConfigPath, $rendered, $utf8NoBom)

# Write proxy-meta.json for helper scripts
$meta = @{
    HttpPort   = $HttpPort
    SocksPort  = $SocksPort
    TaskName   = $TaskName
    ServerAddress = $ServerAddress
    Residential = [bool]$Residential
    ResidentialGoogle = [bool]$ResidentialGoogle
    ResidentialUpstreamPort = $ResidentialUpstreamPort
    ResidentialSocksPort = $ResidentialSocksPort
    ResidentialHttpPort = $ResidentialHttpPort
} | ConvertTo-Json
[System.IO.File]::WriteAllText((Join-Path $InstallDir "proxy-meta.json"), $meta, $utf8NoBom)

& $XrayExe run -test -c $ConfigPath
if ($LASTEXITCODE -ne 0) { throw "xray config validation failed!" }

# Copy helper scripts
foreach ($name in @("ensure-proxy.ps1", "launch-antigravity.ps1")) {
    $src = Get-Content (Join-Path $PSScriptRoot $name) -Raw
    [System.IO.File]::WriteAllText((Join-Path $InstallDir $name), $src, $utf8Bom)
}
Copy-Item (Join-Path $PSScriptRoot "start-proxy.cmd") (Join-Path $InstallDir "start-proxy.cmd") -Force
Copy-Item (Join-Path $PSScriptRoot "xray-hidden.vbs") (Join-Path $InstallDir "xray-hidden.vbs") -Force

# 4. Register Scheduled Task (AtLogOn, truly windowless via wscript.exe, auto-restart)
if (-not $SkipTask) {
    Write-Host "[3/6] Registering Scheduled Task '$TaskName'..." -ForegroundColor Cyan
    $Action = New-ScheduledTaskAction `
        -Execute "$env:SystemRoot\System32\wscript.exe" `
        -Argument "//B //Nologo `"$InstallDir\xray-hidden.vbs`"" `
        -WorkingDirectory $InstallDir
    $Trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $Settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
        -RestartCount 999 `
        -RestartInterval (New-TimeSpan -Minutes 1) `
        -Hidden
    Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $Action `
        -Trigger $Trigger `
        -Settings $Settings `
        -RunLevel Limited `
        -Force | Out-Null
}

# 5. Configure WinINET System Proxy (preserve standard local/LAN bypasses)
Write-Host "[4/6] Configuring WinINET system proxy (127.0.0.1:$HttpPort)..." -ForegroundColor Cyan
$regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
Set-ItemProperty -Path $regPath -Name ProxyEnable -Value 1
Set-ItemProperty -Path $regPath -Name ProxyServer -Value "127.0.0.1:$HttpPort"
$curOverride = (Get-ItemProperty -Path $regPath -Name ProxyOverride -ErrorAction SilentlyContinue).ProxyOverride
if (-not $curOverride) {
    $defaultBypass = "<local>;localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*"
    Set-ItemProperty -Path $regPath -Name ProxyOverride -Value $defaultBypass
}

# 6. Create Desktop shortcut for Antigravity with pre-flight proxy check
if (-not $SkipShortcut) {
    Write-Host "[5/6] Creating Desktop shortcut 'Antigravity-Proxy.lnk'..." -ForegroundColor Cyan
    $pwshPath = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
    if (-not $pwshPath) { $pwshPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" }
    $sh = New-Object -ComObject WScript.Shell
    $lnkPath = Join-Path ([Environment]::GetFolderPath("Desktop")) "Antigravity-Proxy.lnk"
    $sc = $sh.CreateShortcut($lnkPath)
    $sc.TargetPath = $pwshPath
    $sc.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$InstallDir\launch-antigravity.ps1`""
    $sc.WorkingDirectory = $InstallDir
    $agyExe = Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe"
    if (Test-Path $agyExe) { $sc.IconLocation = "$agyExe,0" }
    $sc.Save()
}

# 7. Add gemini wrapper function to PowerShell profiles
if (-not $SkipProfile) {
    Write-Host "[6/6] Installing PowerShell 'gemini' proxy wrapper..." -ForegroundColor Cyan
    $wrapper = @"
# >>> xray-proxy gemini wrapper >>>
function gemini {
    & "$InstallDir\ensure-proxy.ps1"
    if (`$LASTEXITCODE -ne 0) { return }

    `$oldHttp  = `$env:HTTP_PROXY
    `$oldHttps = `$env:HTTPS_PROXY
    `$oldNo    = `$env:NO_PROXY
    try {
        `$env:HTTP_PROXY  = "http://127.0.0.1:$HttpPort"
        `$env:HTTPS_PROXY = "http://127.0.0.1:$HttpPort"
        `$env:NO_PROXY    = "localhost,127.0.0.1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"
        `$bin = Get-Command gemini -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not `$bin) {
            Write-Error "gemini CLI not found in PATH. Install via: npm i -g @google/gemini-cli"
            return
        }
        & `$bin @args
    } finally {
        `$env:HTTP_PROXY  = `$oldHttp
        `$env:HTTPS_PROXY = `$oldHttps
        `$env:NO_PROXY    = `$oldNo
    }
}
# <<< xray-proxy gemini wrapper <<<
"@

    $profiles = @(
        "$env:USERPROFILE\Documents\PowerShell\Microsoft.PowerShell_profile.ps1",
        "$env:USERPROFILE\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1"
    )
    foreach ($pf in $profiles) {
        $dir = Split-Path -Parent $pf
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $existing = if (Test-Path $pf) { Get-Content $pf -Raw -ErrorAction SilentlyContinue } else { "" }
        if ($null -eq $existing) { $existing = "" }
        if ($existing -match '(?s)# >>> xray-proxy gemini wrapper >>>.*?# <<< xray-proxy gemini wrapper <<<') {
            $updated = [regex]::Replace($existing, '(?s)# >>> xray-proxy gemini wrapper >>>.*?# <<< xray-proxy gemini wrapper <<<', $wrapper)
        } else {
            $updated = ($existing.TrimEnd() + "`r`n`r`n" + $wrapper + "`r`n").TrimStart()
        }
        [System.IO.File]::WriteAllText($pf, $updated, $utf8Bom)
    }
}

# 8. Start/reload Xray and run self-test
if (-not $SkipSelfTest) {
    Write-Host "`n=== Running Self-Test ===" -ForegroundColor Cyan
    Get-Process xray -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 300
    & (Join-Path $InstallDir "ensure-proxy.ps1") -CheckGoogle
    if ($LASTEXITCODE -ne 0) { throw "ensure-proxy.ps1 self-test failed (exit=$LASTEXITCODE)" }

    $c1 = & curl.exe -k -s -o NUL -w "HTTP=%{http_code} TIME=%{time_total}s" -x "http://127.0.0.1:$HttpPort" https://daily-cloudcode-pa.googleapis.com
    $c2 = & curl.exe -k -s -o NUL -w "HTTP=%{http_code} TIME=%{time_total}s" -x "http://127.0.0.1:$HttpPort" https://antigravity.google
    $c3 = & curl.exe -k -s -o NUL -w "HTTP=%{http_code} TIME=%{time_total}s" -x "http://127.0.0.1:$HttpPort" http://c.pki.goog/r/r4.crl
    $ip = (& curl.exe -k -s -x "http://127.0.0.1:$HttpPort" https://ipinfo.io/ip).Trim()
    $bd = & curl.exe -k -s -o NUL -w "HTTP=%{http_code} TIME=%{time_total}s" -x "http://127.0.0.1:$HttpPort" https://www.baidu.com

    Write-Host "daily-cloudcode-pa : $c1"
    Write-Host "antigravity.google : $c2"
    Write-Host "c.pki.goog/r/r4.crl: $c3"
    $ipExpect = if ($ExpectedEgressIp) { $ExpectedEgressIp } elseif ($ResidentialGoogle) { "residential exit via 127.0.0.1:$ResidentialUpstreamPort" } else { $ServerAddress }
    Write-Host "ipinfo.io/ip       : $ip (expected: $ipExpect)"
    Write-Host "www.baidu.com      : $bd (direct)"
    if ($Residential) {
        $rIp = (& curl.exe -k -s -x "http://127.0.0.1:$ResidentialHttpPort" https://ipinfo.io/ip).Trim()
        Write-Host "resi egress IP     : $rIp (via 127.0.0.1:$ResidentialHttpPort)"
    }
    Write-Host "`nALL DONE!" -ForegroundColor Green
}

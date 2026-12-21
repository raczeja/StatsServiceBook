# make-screenshots.ps1 — build the test container, run it, take screenshots of
# all pages and bike-service modal states, save to test/screenshots/, stop the container.
#
# Run from anywhere (uses $PSScriptRoot):
#   powershell -ExecutionPolicy Bypass -File test\make-screenshots.ps1
#
# Requires: Podman (running machine), Node.js >= 18.
# Reuses the Playwright install from run-tests.ps1 (strava-test-run in %TEMP%).

$ErrorActionPreference = 'Stop'
$TestDir    = $PSScriptRoot                          # test/
$ScriptDir  = Split-Path -Parent $TestDir            # repo root (Podman build context)
$OutDir     = Join-Path $TestDir 'screenshots'
$Container  = 'stravame-screenshots'
$Image      = 'stravame-test'
$HostPort   = if ($env:STRAVA_TEST_PORT) { [int]$env:STRAVA_TEST_PORT } else {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    try { $listener.Start(); ($listener.LocalEndpoint).Port } finally { $listener.Stop() }
}
$ContainerPort = 8080

# ---- 1. Build images: production first, then test on top ---------------------
Write-Host "==> Building production image 'stravame-prod' (context: $ScriptDir) ..."
$BuildNet = @(); if ($env:PODMAN_BUILD_NETWORK) { $BuildNet = @("--network=$env:PODMAN_BUILD_NETWORK") }
& podman build @BuildNet -t stravame-prod $ScriptDir
if ($LASTEXITCODE -ne 0) { throw "podman build (production) failed" }

Write-Host "==> Building test image '$Image' on top of 'stravame-prod' ..."
& podman build @BuildNet -f "$(Join-Path $TestDir 'Containerfile')" --build-arg BASE=stravame-prod -t $Image $ScriptDir
if ($LASTEXITCODE -ne 0) { throw "podman build (test) failed" }

# ---- 2. Start the container --------------------------------------------------
Write-Host "==> Starting container '$Container' on :$HostPort ..."
& podman rm -f $Container 2>$null
& podman run --cgroups=disabled -d --name $Container -p "${HostPort}:$ContainerPort" $Image
if ($LASTEXITCODE -ne 0) { throw "podman run failed" }

# ---- 3. Resolve the host to use for HTTP access --------------------------------
# On Windows + WSL2-backed Podman, localhost port-forwarding can be blocked by
# the host firewall. Detect the Podman machine's WSL2 IP and use that instead.
$TestHost = if ($env:TEST_HOST) { $env:TEST_HOST } else { "localhost" }
if (-not $env:TEST_HOST) {
    # Detect Podman machine WSL2 IP — use Start-Job so the subprocess runs from
    # a normal Windows path, avoiding a hang when this script is invoked from a
    # UNC path (\\wsl.localhost\...).
    try {
        $job = Start-Job { & wsl -d podman-machine-default ip addr show eth0 2>$null }
        if (Wait-Job $job -Timeout 5) {
            $podmanIP = (Receive-Job $job | Select-String "inet " | Select-Object -First 1) `
                -replace '.*inet (\d+\.\d+\.\d+\.\d+).*','$1'
            if ("$podmanIP".Trim() -match '^\d+\.\d+\.\d+\.\d+$') { $TestHost = "$podmanIP".Trim() }
        } else { Stop-Job $job }
        Remove-Job $job -ErrorAction SilentlyContinue
    } catch {}
}
Write-Host "==> Using host '$TestHost' for HTTP checks ..."

# ---- 4. Wait for httpd to become ready ------------------------------------------
Write-Host "==> Waiting for httpd to become ready ..."
$ready = $false
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Seconds 1
    try {
        $null = Invoke-WebRequest -Uri "http://${TestHost}:$HostPort/strava/me/index.html" `
                                  -UseBasicParsing -TimeoutSec 2
        $ready = $true; break
    } catch { Write-Host "  [$i] not yet ready ..."; }
}
if (-not $ready) {
    Write-Host "==> Container logs:"
    & podman logs $Container
    throw "httpd did not become ready in 30 s"
}
Write-Host "   httpd is ready."

# ---- 5. Set up Playwright (shared with run-tests.ps1) -------------------------
# Reuse the same strava-test-run dir so Playwright/Chromium don't re-download.
$TmpDir = Join-Path ([System.IO.Path]::GetTempPath()) "strava-test-run"
New-Item -ItemType Directory -Force $TmpDir | Out-Null
Write-Host "==> Playwright dir: $TmpDir"
Push-Location $TmpDir
try {
    if (-not (Test-Path (Join-Path $TmpDir 'node_modules\.bin\playwright'))) {
        Write-Host "==> Installing @playwright/test ..."
        & npm init -y 2>&1 | Out-Null
        & npm install --save-dev @playwright/test 2>&1 | Where-Object { $_ -match 'added|warn|error' }
        if ($LASTEXITCODE -ne 0) { throw "npm install @playwright/test failed" }
        Write-Host "==> Installing Chromium ..."
        & npx playwright install chromium 2>&1 | Select-Object -Last 5
    }

    Copy-Item (Join-Path $TestDir 'screenshot.mjs') (Join-Path $TmpDir 'screenshot.mjs') -Force

    # ---- 6. Take screenshots --------------------------------------------------
    Write-Host "==> Taking screenshots ..."
    New-Item -ItemType Directory -Force $OutDir | Out-Null
    $env:TEST_PORT = $HostPort
    $env:TEST_HOST = $TestHost
    & node screenshot.mjs $OutDir
    $LastExit = $LASTEXITCODE
    Remove-Item Env:TEST_PORT -ErrorAction SilentlyContinue
    Remove-Item Env:TEST_HOST -ErrorAction SilentlyContinue
    if ($LastExit -ne 0) { throw "screenshot.mjs failed — check container logs" }
} finally {
    Pop-Location
    # ---- 7. Stop the container -----------------------------------------------
    Write-Host "==> Stopping container ..."
    & podman stop $Container 2>$null | Out-Null
    & podman rm   $Container 2>$null | Out-Null
    # Note: $TmpDir is shared with run-tests.ps1 — not cleaned up here.
}

Write-Host ""
Write-Host "Done. Screenshots saved to: $OutDir"
Get-ChildItem $OutDir -Filter '*.png' | Sort-Object Name | ForEach-Object {
    $kb = [math]::Round($_.Length / 1024); Write-Host "  $($_.Name)  ($kb KB)"
}

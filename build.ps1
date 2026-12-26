# Xujie editor release build script (ASCII-only for Windows PowerShell 5.1 compatibility).
param(
    [string]$SignPfx = $env:XUJIE_SIGN_PFX,
    [string]$SignPassword = $env:XUJIE_SIGN_PFX_PASSWORD,
    [string]$TimestampUrl = 'http://timestamp.digicert.com',
    [string]$SignTool = 'signtool.exe'
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$parent = Split-Path -Parent $root
$appDir = Join-Path $parent 'app'
Push-Location $root
try {
    Write-Host '[build] cargo build --release --locked'
    & cargo build --release --locked
    if ($LASTEXITCODE -ne 0) { throw "cargo build failed with exit code $LASTEXITCODE" }

    $targetDir = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $root 'target' }
    $releaseDir = Join-Path $targetDir 'release'
    $builtExe = Join-Path $releaseDir 'xujie.exe'
    if (-not (Test-Path -LiteralPath $builtExe)) { throw "Built executable not found: $builtExe" }
    New-Item -ItemType Directory -Force -Path $appDir | Out-Null
    $appName = [string]([char]0x53D9) + [string]([char]0x754C) + '.exe'
    Copy-Item -LiteralPath $builtExe -Destination (Join-Path $appDir $appName) -Force

    $buildRoot = Join-Path $releaseDir 'build\webview2-com-sys'
    $loader = $null
    if (Test-Path -LiteralPath $buildRoot) {
        $loader = Get-ChildItem -LiteralPath $buildRoot -Recurse -Filter 'WebView2Loader.dll' |
            Where-Object { $_.FullName -match '\\out\\x64\\' } | Select-Object -First 1
    }
    if (-not $loader) {
        $cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
        $srcRoot = Join-Path $cargoHome 'registry\src'
        if (Test-Path -LiteralPath $srcRoot) {
            $loader = Get-ChildItem -LiteralPath $srcRoot -Recurse -Filter 'WebView2Loader.dll' -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -match 'webview2-com-sys' -and $_.FullName -match '\\x64\\' } | Select-Object -First 1
        }
    }
    if (-not $loader) { throw 'WebView2Loader.dll (x64) not found in Cargo build output or registry sources.' }
    Copy-Item -LiteralPath $loader.FullName -Destination (Join-Path $appDir 'WebView2Loader.dll') -Force
    $usageSource = Get-ChildItem -LiteralPath (Join-Path $root 'docs') -Filter '*.txt' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($usageSource) { Copy-Item -LiteralPath $usageSource.FullName -Destination (Join-Path $appDir $usageSource.Name) -Force }
    $publishedExe = Join-Path $appDir $appName
    if ($SignPfx) {
        # Real SmartScreen trust needs a trusted Authenticode certificate (EV or OV, with reputation).
        # A self-signed certificate is still untrusted and will not remove the warning for other users.
        if (-not (Test-Path -LiteralPath $SignPfx)) { throw "Signing certificate not found: $SignPfx" }
        $tool = Get-Command $SignTool -ErrorAction SilentlyContinue
        if (-not $tool) { throw 'signtool.exe not found. Install the Windows SDK or pass -SignTool with its full path.' }
        $signArgs = @('sign', '/fd', 'SHA256', '/f', $SignPfx)
        if ($SignPassword) { $signArgs += @('/p', $SignPassword) }
        $signArgs += @('/tr', $TimestampUrl, '/td', 'SHA256', $publishedExe)
        & $tool.Source @signArgs
        if ($LASTEXITCODE -ne 0) { throw "signtool failed with exit code $LASTEXITCODE" }
        $sig = Get-AuthenticodeSignature -LiteralPath $publishedExe
        if ($sig.Status -ne 'Valid') { Write-Warning "Signature status: $($sig.Status) - use a certificate trusted on target machines." }
        else { Write-Host "[build] Authenticode signed by $($sig.SignerCertificate.Subject)" }
    } else {
        Write-Host '[build] Authenticode signing skipped. Supply -SignPfx to sign a trusted release; unsigned builds may trigger SmartScreen.'
    }
    Write-Host "[build] Published to $appDir"
} finally {
    Pop-Location
}

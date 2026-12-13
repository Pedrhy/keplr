<#
.SYNOPSIS
    Builds both Keplr-Portable-win64.zip, Keplr-Setup-win64.exe, and SHA256SUMS.txt in dist/.
#>
param(
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..").Path
$distDir = Join-Path $root "dist"
$stageDir = Join-Path $distDir "portable-stage"
$zipPath = Join-Path $distDir "Keplr-Portable-win64.zip"
$setupExe = Join-Path $distDir "Keplr-Setup-win64.exe"
$issPath = Join-Path $root "installer\keplr_setup.iss"

# Step 1: Build and stage Portable ZIP
$portableScript = Join-Path $PSScriptRoot "build_portable.ps1"
if ($SkipBuild) {
    & $portableScript -OutDir $stageDir -ZipPath $zipPath -SkipBuild
} else {
    & $portableScript -OutDir $stageDir -ZipPath $zipPath
}

# Step 2: Find Inno Setup Compiler (ISCC.exe)
$isccCandidates = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
)
$iscc = $isccCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
    $cmdIscc = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($cmdIscc) { $iscc = $cmdIscc.Source }
}
if (-not $iscc) {
    throw "Inno Setup 6 (ISCC.exe) was not found. Install JRSoftware.InnoSetup."
}

# Step 3: Compile Setup installer
& $iscc "/DStageDir=$stageDir" $issPath
if ($LASTEXITCODE -ne 0) {
    throw "ISCC.exe failed with exit code $LASTEXITCODE"
}
if (-not (Test-Path $setupExe)) {
    throw "Expected installer not found at $setupExe"
}

# Step 4: Generate SHA256SUMS.txt
$sumsPath = Join-Path $distDir "SHA256SUMS.txt"
$jfPkg = Join-Path $distDir "keplr-jellyfin.keplr-plugin"
$artifacts = @($zipPath, $setupExe, $jfPkg) | Where-Object { Test-Path $_ }
$lines = foreach ($file in $artifacts) {
    $hash = (Get-FileHash -Path $file -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $(Split-Path $file -Leaf)"
}
Set-Content -Path $sumsPath -Value $lines -Encoding ASCII

Write-Host "Release artifacts ready in $distDir"
Get-Content $sumsPath | Write-Host

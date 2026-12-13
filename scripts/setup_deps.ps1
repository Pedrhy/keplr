<#
.SYNOPSIS
    Fetches libmpv-dev (shinchiro/mpv-winbuild-cmake) and generates MSVC libmpv.lib on Windows.
#>
param(
    [string]$TargetDir = "$PSScriptRoot\..\third_party\libmpv"
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null

$sevenZip = Get-Command 7z -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue
if (-not $sevenZip) {
    $sevenZip = Get-ChildItem @("C:\Program Files\7-Zip", "C:\Program Files (x86)\7-Zip") -Filter "7z.exe" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $sevenZip) {
    $sevenZip = "$env:TEMP\7zr.exe"
    if (-not (Test-Path $sevenZip)) {
        Invoke-WebRequest -Uri "https://www.7-zip.org/a/7zr.exe" -OutFile $sevenZip
    }
}

Write-Host "Fetching latest shinchiro/mpv-winbuild-cmake mpv-dev-x86_64 release..."
$rel = Invoke-RestMethod -Uri "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest" -Headers @{"User-Agent"="KeplrSetup"}
$asset = $rel.assets | Where-Object { $_.name -match "^mpv-dev-x86_64-\d+" } | Select-Object -First 1
if (-not $asset) {
    throw "Could not locate mpv-dev-x86_64 asset in latest release."
}

$archive = Join-Path $env:TEMP $asset.name
Write-Host "Downloading $($asset.name)..."
Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $archive -Headers @{"User-Agent"="KeplrSetup"}

Write-Host "Extracting to $TargetDir..."
& $sevenZip x $archive "-o$TargetDir" -y | Out-Null
Remove-Item $archive -Force

# Generate MSVC libmpv.lib from libmpv-2.dll exports
$dllPath = Join-Path $TargetDir "libmpv-2.dll"
$defPath = Join-Path $TargetDir "libmpv.def"
$libPath = Join-Path $TargetDir "libmpv.lib"
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if ((Test-Path $dllPath) -and (Test-Path $vswhere)) {
    $vsPath = & $vswhere -latest -products * -property installationPath | Select-Object -First 1
    $vcvars = Join-Path $vsPath "VC\Auxiliary\Build\vcvars64.bat"
    if (Test-Path $vcvars) {
        $expTmp = Join-Path $env:TEMP "mpv_exports.txt"
        cmd /c "`"$vcvars`" && dumpbin /exports `"$dllPath`" > `"$expTmp`""
        python -c @"
import re
lines = open(r'$expTmp', encoding='utf-8', errors='ignore').read().splitlines()
exports, in_tbl = [], False
for line in lines:
    if 'ordinal hint RVA' in line:
        in_tbl = True; continue
    if in_tbl:
        if 'Summary' in line: break
        m = re.match(r'^\s*\d+\s+[0-9A-Fa-f]+\s+[0-9A-Fa-f]+\s+(\S+)', line)
        if m: exports.append(m.group(1))
with open(r'$defPath', 'w', encoding='utf-8') as f:
    f.write('LIBRARY libmpv-2.dll\nEXPORTS\n')
    for e in exports: f.write(f'    {e}\n')
"@
        cmd /c "`"$vcvars`" && lib /def:`"$defPath`" /machine:x64 /out:`"$libPath`""
        Write-Host "Generated MSVC import library: $libPath"
    }
}

Write-Host "libmpv setup complete."

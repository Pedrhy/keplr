<#
.SYNOPSIS
    Builds a self-contained portable Windows release of Keplr (Rust core + Qt 6 QML + libmpv).
#>
param(
    [string]$OutDir = "$PSScriptRoot\..\dist\portable-stage",
    [string]$ZipPath = "$PSScriptRoot\..\dist\Keplr-Portable-win64.zip",
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..").Path
$buildDir = Join-Path $root "build"

function Find-VsDevCmd {
    $candidates = @(
        "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $inst = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($inst) {
            $vc = Join-Path $inst "VC\Auxiliary\Build\vcvars64.bat"
            if (Test-Path $vc) { return $vc }
        }
    }
    throw "Visual Studio C++ x64 build tools (vcvars64.bat) not found."
}

function Find-QtBin {
    if ($env:Qt6_DIR -and (Test-Path (Join-Path $env:Qt6_DIR "bin\qmake.exe"))) {
        return (Join-Path $env:Qt6_DIR "bin")
    }
    if ($env:QT_ROOT_DIR -and (Test-Path (Join-Path $env:QT_ROOT_DIR "bin\qmake.exe"))) {
        return (Join-Path $env:QT_ROOT_DIR "bin")
    }
    if (Test-Path "C:\Qt\6.8.3\msvc2022_64\bin\qmake.exe") {
        return "C:\Qt\6.8.3\msvc2022_64\bin"
    }
    throw "Qt 6 MSVC x64 bin directory not found. Set Qt6_DIR or install Qt 6."
}

function Invoke-VsBuild {
    $vcvars = Find-VsDevCmd
    $qtBin = Find-QtBin
    $qtRoot = Split-Path $qtBin -Parent
    $cargoBin = Join-Path $env:USERPROFILE ".cargo\bin"

    $extraPaths = @($cargoBin, $qtBin)
    $vsBase = Split-Path (Split-Path (Split-Path (Split-Path $vcvars)))
    $cmakeDir = Join-Path $vsBase "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin"
    $ninjaDir = Join-Path $vsBase "Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja"
    if (Test-Path $cmakeDir) { $extraPaths += $cmakeDir }
    if (Test-Path $ninjaDir) { $extraPaths += $ninjaDir }

    $joinedPath = ($extraPaths -join ";")
    $prevPath = $env:PATH
    $prevPrefix = $env:CMAKE_PREFIX_PATH
    try {
        $env:PATH = "$joinedPath;$prevPath"
        $env:CMAKE_PREFIX_PATH = $qtRoot
        $cmdLine = "call `"$vcvars`" && cmake -B `"$buildDir`" -S `"$root`" -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build `"$buildDir`" --target keplr --parallel"
        cmd /c $cmdLine
    } finally {
        $env:PATH = $prevPath
        $env:CMAKE_PREFIX_PATH = $prevPrefix
    }
    if ($LASTEXITCODE -ne 0) {
        throw "CMake Release build failed with exit code $LASTEXITCODE"
    }
}

Push-Location $root
try {
    if (-not $SkipBuild) {
        Invoke-VsBuild
    }

    if (-not (Test-Path (Join-Path $buildDir "keplr.exe"))) {
        throw "keplr.exe not found in $buildDir"
    }

    $distParent = Split-Path $ZipPath -Parent
    New-Item -ItemType Directory -Force -Path $distParent | Out-Null
    Remove-Item -Recurse -Force $OutDir -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

    # Copy executable and runtime DLLs
    Copy-Item (Join-Path $buildDir "keplr.exe") $OutDir
    Copy-Item (Join-Path $buildDir "*.dll") $OutDir -ErrorAction SilentlyContinue
    $thirdPartyMpv = Join-Path $root "third_party\libmpv\libmpv-2.dll"
    if (-not (Test-Path (Join-Path $OutDir "libmpv-2.dll")) -and (Test-Path $thirdPartyMpv)) {
        Copy-Item $thirdPartyMpv $OutDir
    }

    # Bundle app-local MSVC C++ 2015-2022 Runtime DLLs (vcruntime140*, msvcp140*, concrt140)
    # so Keplr runs cleanly on bare Windows 10/11 and Windows Sandbox without requiring VC++ Redist.
    $vcvarsPath = Find-VsDevCmd
    $vcDir = Split-Path (Split-Path (Split-Path $vcvarsPath))
    $redistRoot = Join-Path $vcDir "Redist\MSVC"
    $crtDir = $null
    if (Test-Path $redistRoot) {
        $crtDir = Get-ChildItem $redistRoot -Recurse -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch "debug_nonredist|onecore" -and $_.FullName -match "\\x64\\Microsoft\.VC14\d*\.CRT$" } |
            Sort-Object FullName -Descending |
            Select-Object -First 1 -ExpandProperty FullName
    }
    if ($crtDir -and (Test-Path $crtDir)) {
        Get-ChildItem $crtDir -Filter "*.dll" | ForEach-Object {
            Copy-Item $_.FullName $OutDir -Force
        }
        Write-Host "Bundled MSVC CRT runtime DLLs from: $crtDir"
    } else {
        $crtFallback = @(
            "vcruntime140.dll", "vcruntime140_1.dll", "vcruntime140_threads.dll",
            "msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll",
            "msvcp140_atomic_wait.dll", "msvcp140_codecvt_ids.dll", "concrt140.dll"
        )
        foreach ($dll in $crtFallback) {
            $sysDll = Join-Path "$env:WINDIR\System32" $dll
            if (Test-Path $sysDll) { Copy-Item $sysDll $OutDir -Force }
        }
        Write-Host "Bundled MSVC CRT runtime DLLs from System32 fallback"
    }

    # Copy deployed Qt runtime plugin & QML folders generated by windeployqt
    $runtimeDirs = @(
        "generic", "iconengines", "imageformats", "networkinformation",
        "platforms", "qml", "qmltooling", "styles", "tls"
    )
    foreach ($dir in $runtimeDirs) {
        $src = Join-Path $buildDir $dir
        if (Test-Path $src) {
            Copy-Item $src (Join-Path $OutDir $dir) -Recurse -Force
        }
    }

    # Portable marker triggers ./data storage next to keplr.exe
    New-Item -ItemType File -Force -Path (Join-Path $OutDir "portable.flag") | Out-Null

    # Export standalone .keplr-plugin archives into dist/ without preinstalling plugins into portable-stage/
    $jfDir = Join-Path $root "plugins\keplr.streaming.jellyfin"
    if (Test-Path $jfDir) {
        $jfPkgZip = Join-Path $distParent "keplr-jellyfin.zip"
        $jfPkg = Join-Path $distParent "keplr-jellyfin.keplr-plugin"
        Remove-Item -Force $jfPkgZip, $jfPkg -ErrorAction SilentlyContinue
        Compress-Archive -Path "$jfDir\*" -DestinationPath $jfPkgZip -CompressionLevel Optimal
        Move-Item -Path $jfPkgZip -Destination $jfPkg -Force
        Write-Host "Standalone Jellyfin plugin package created: $jfPkg"
    }

    if (Test-Path (Join-Path $root "LICENSE")) {
        Copy-Item (Join-Path $root "LICENSE") $OutDir -Force
    }
    if (Test-Path (Join-Path $root "README.md")) {
        Copy-Item (Join-Path $root "README.md") $OutDir -Force
    }

    Remove-Item -Force $ZipPath -ErrorAction SilentlyContinue
    Compress-Archive -Path "$OutDir\*" -DestinationPath $ZipPath -CompressionLevel Optimal
    Write-Host "Portable staging directory: $OutDir"
    Write-Host "Portable archive created: $ZipPath"
} finally {
    Pop-Location
}

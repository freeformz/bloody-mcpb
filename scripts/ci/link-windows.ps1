<#
.SYNOPSIS
    Compiles and links the Windows LLVM IR that `blood build --emit ir` wrote on Linux.

.DESCRIPTION
    Blood 0.0.19 has no Windows toolchain archive, so a Windows executable is built in two steps: Linux emits LLVM IR
    and a bootstrap.ps1, and this script runs that with the runner's clang, lld-link, MSVC and Windows SDK. It then
    embeds the application manifest, which the IR route leaves out, and checks the PE machine type.
#>
param(
    [Parameter(Mandatory = $true)][string]$IrDir,
    [Parameter(Mandatory = $true)][ValidateSet('x86_64', 'arm64')][string]$Arch,
    [Parameter(Mandatory = $true)][string]$Out
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$vsArch = if ($Arch -eq 'arm64') { 'arm64' } else { 'amd64' }
$machine = if ($Arch -eq 'arm64') { 0xAA64 } else { 0x8664 }
$manifest = Join-Path $PSScriptRoot 'bmcpb.manifest'
$outPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
$irPath = (Resolve-Path -LiteralPath $IrDir).Path

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vsPath = & $vswhere -latest -products * -property installationPath
if (-not $vsPath) { throw 'link-windows: Visual Studio was not found' }
& (Join-Path $vsPath 'Common7\Tools\Launch-VsDevShell.ps1') -Arch $vsArch -SkipAutomaticLocation | Out-Null

# Prefer the standalone LLVM so that clang and lld-link come from the same release.
$llvmClang = Join-Path $env:ProgramFiles 'LLVM\bin\clang.exe'
if (Test-Path -LiteralPath $llvmClang) { $env:CC = $llvmClang }

& pwsh -NoProfile -File (Join-Path $irPath 'bootstrap.ps1')
if ($LASTEXITCODE -ne 0) { throw "link-windows: bootstrap.ps1 failed ($LASTEXITCODE)" }

# bootstrap.ps1 always names its output blood0.exe.
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $outPath) | Out-Null
Copy-Item -LiteralPath (Join-Path $irPath 'blood0.exe') -Destination $outPath -Force

& mt.exe -nologo -manifest $manifest "-outputresource:$outPath;#1"
if ($LASTEXITCODE -ne 0) { throw "link-windows: mt.exe failed ($LASTEXITCODE)" }

$bytes = [System.IO.File]::ReadAllBytes($outPath)
$peOffset = [System.BitConverter]::ToInt32($bytes, 0x3C)
$found = [System.BitConverter]::ToUInt16($bytes, $peOffset + 4)
if ($found -ne $machine) {
    throw ('link-windows: {0} has PE machine 0x{1:X4}, want 0x{2:X4}' -f $outPath, $found, $machine)
}
Write-Host "link-windows: wrote $outPath"

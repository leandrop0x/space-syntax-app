<#
.SYNOPSIS
    Package the built Windows x64 Release bundle into a single-click Inno Setup installer.
    Optionally Authenticode-signs the app binaries and final installer when -Sign is passed.

.EXAMPLE
    pwsh -File tools\build-windows-installer.ps1
    pwsh -File tools\build-windows-installer.ps1 -Sign
#>
param(
    [switch]$Sign
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root = Split-Path -Parent $PSScriptRoot
$Pubspec = Get-Content (Join-Path $Root "app\pubspec.yaml") -Raw
if ($Pubspec -notmatch '(?m)^version:\s*([^\s+]+)\+(\d+)') {
    throw "Could not parse version from app\pubspec.yaml"
}
$BuildName = $Matches[1]
$BuildNum  = $Matches[2]

$BundleDir = Join-Path $Root "app\build\windows\x64\runner\Release"
$Exe = Join-Path $BundleDir "SpaceSyntaxApp.exe"
$Dll = Join-Path $BundleDir "ss_ffi.dll"
if (-not (Test-Path $Exe) -or -not (Test-Path $Dll)) {
    throw "Release bundle missing ($Exe or $Dll). Run tools\build-windows.ps1 first."
}

$IconFile = Join-Path $Root "app\windows\runner\resources\app_icon.ico"
$IssFile  = Join-Path $Root "tools\windows-installer.iss"
$OutDir   = Join-Path $Root "app\build\windows"

# Locate desktop x64 Microsoft.VC143.CRT redistributable DLLs (prefer non-onecore desktop CRT)
$CrtCandidates = @(Get-ChildItem "C:\Program Files (x86)\Microsoft Visual Studio" -Recurse -Filter "vcruntime140.dll" -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\x64\\Microsoft\.VC143\.CRT\\' })
$CrtFile = $CrtCandidates | Where-Object { $_.FullName -notmatch '\\onecore\\' } | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $CrtFile) { $CrtFile = $CrtCandidates | Sort-Object FullName -Descending | Select-Object -First 1 }
if (-not $CrtFile) {
    throw "Could not find MSVC x64 Microsoft.VC143.CRT redistributable DLLs under Visual Studio."
}
$CrtDir = $CrtFile.DirectoryName

# Locate Inno Setup compiler (ISCC.exe)
$Iscc = @(
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 7\ISCC.exe",
    "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    "C:\Program Files\Inno Setup 7\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $Iscc) {
    throw "Inno Setup compiler (ISCC.exe) not found."
}

if ($Sign) {
    $BinariesToSign = @($Exe, $Dll) + @(Get-ChildItem $BundleDir -Filter "*_plugin.dll" | Select-Object -ExpandProperty FullName)
    & (Join-Path $Root "tools\sign-windows.ps1") -Files $BinariesToSign
}

Write-Host "== Building SpaceSyntaxApp Windows x64 installer ($BuildName+$BuildNum)"
Write-Host "   CRT dir: $CrtDir"
& $Iscc `
    "/DMyAppVersion=$BuildName" `
    "/DMyAppBuild=$BuildNum" `
    "/DSourceDir=$BundleDir" `
    "/DCrtDir=$CrtDir" `
    "/DIconFile=$IconFile" `
    "/DOutputDir=$OutDir" `
    $IssFile
if ($LASTEXITCODE -ne 0) { throw "ISCC failed with exit code $LASTEXITCODE" }

$SetupExe = Join-Path $OutDir "SpaceSyntaxApp-Setup-$BuildName-$BuildNum-x64.exe"
if (-not (Test-Path $SetupExe)) { throw "Expected installer not found at $SetupExe" }

if ($Sign) {
    & (Join-Path $Root "tools\sign-windows.ps1") -Files @($SetupExe)
}

$Hash = (Get-FileHash -Path $SetupExe -Algorithm SHA256).Hash.ToLowerInvariant()
$Size = (Get-Item $SetupExe).Length
Write-Host "   installer: $SetupExe"
Write-Host "   size     : $Size bytes"
Write-Host "   sha256   : $Hash"
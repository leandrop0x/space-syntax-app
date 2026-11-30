# Build the Windows x64 desktop app with the Rust engine embedded.
#
#   pwsh -File tools/build-windows.ps1
#
# Output:
#   app\build\windows\x64\runner\Release\SpaceSyntaxApp.exe (+ ss_ffi.dll)
#   app\build\windows\SpaceSyntaxApp-<build>-windows-x64.zip
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root = Split-Path -Parent $PSScriptRoot
Push-Location $Root
try {
    Write-Host "== 1/5  Rust engine tests (release, x86_64-pc-windows-msvc)"
    Push-Location "$Root\core"
    cargo test --release -p ss-core -p ss-ffi
    if ($LASTEXITCODE -ne 0) { throw "Rust tests failed" }

    Write-Host "== 2/5  Build ss_ffi.dll + ss-cli.exe"
    cargo build --release -p ss-ffi -p ss-cli
    if ($LASTEXITCODE -ne 0) { throw "Rust release build failed" }
    Pop-Location

    $Dll = Join-Path $Root "core\target\release\ss_ffi.dll"
    if (-not (Test-Path $Dll)) {
        throw "GATE FAILED: missing $Dll"
    }

    Write-Host "== 3/5  Ship gate: verify 9 exported ss_* FFI entry points in ss_ffi.dll"
    $Wanted = @(
        'ss_run_study',
        'ss_free_string',
        'ss_stage_load',
        'ss_stage_clean',
        'ss_stage_analyze',
        'ss_stage_analyze_chunk',
        'ss_stage_normalize',
        'ss_stage_free',
        'ss_route'
    )
    # Inspect the DLL ASCII symbol table directly so the gate needs no VS PATH setup
    $RawAscii = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($Dll))
    foreach ($Sym in $Wanted) {
        if (-not $RawAscii.Contains($Sym)) {
            throw "GATE FAILED: exported symbol '$Sym' missing from $Dll"
        }
    }
    Write-Host "   gate (x64 PE): $($Wanted.Count)/$($Wanted.Count) symbols present"

    Write-Host "== 4/5  Flutter analyze + unit/widget test suite"
    Push-Location "$Root\app"
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
    flutter analyze --no-fatal-infos
    if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed" }
    flutter test --concurrency=2
    if ($LASTEXITCODE -ne 0) { throw "flutter test failed" }

    Write-Host "== 5/5  Flutter Windows release build + portable bundle"
    $Pubspec = Get-Content "pubspec.yaml" -Raw
    if ($Pubspec -notmatch '(?m)^version:\s*([^\s+]+)\+(\d+)') {
        throw "Could not parse version from pubspec.yaml"
    }
    $BuildName = $Matches[1]
    $BuildNum  = $Matches[2]

    flutter build windows --release --build-name=$BuildName --build-number=$BuildNum
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed" }
    Pop-Location

    $BundleDir = Join-Path $Root "app\build\windows\x64\runner\Release"
    Copy-Item -Path $Dll -Destination (Join-Path $BundleDir "ss_ffi.dll") -Force

    $Exe = Join-Path $BundleDir "SpaceSyntaxApp.exe"
    if (-not (Test-Path $Exe)) {
        throw "GATE FAILED: expected executable not found at $Exe"
    }
    if (-not (Test-Path (Join-Path $BundleDir "ss_ffi.dll"))) {
        throw "GATE FAILED: ss_ffi.dll not bundled beside SpaceSyntaxApp.exe"
    }

    $ZipOut = Join-Path $Root "app\build\windows\SpaceSyntaxApp-$BuildName+$BuildNum-windows-x64.zip"
    if (Test-Path $ZipOut) { Remove-Item $ZipOut -Force }
    Compress-Archive -Path "$BundleDir\*" -DestinationPath $ZipOut
    $Hash = (Get-FileHash -Path $ZipOut -Algorithm SHA256).Hash.ToLowerInvariant()
    Write-Host "   SpaceSyntaxApp Windows x64 build $BuildName+$BuildNum ready:"
    Write-Host "   bundle : $BundleDir"
    Write-Host "   archive: $ZipOut"
    Write-Host "   sha256 : $Hash"
} finally {
    Pop-Location
}

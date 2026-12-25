<#
.SYNOPSIS
    Sign SpaceSyntaxApp Windows binaries (.exe / .dll) with Authenticode.

.DESCRIPTION
    Supports two signing modes:
      1. Microsoft Azure Trusted Signing (recommended — instant SmartScreen trust, no USB token):
         Set env vars (or pass params):
           AZURE_SIGN_ENDPOINT       e.g. https://eus.codesigning.azure.net/
           AZURE_SIGN_ACCOUNT        e.g. consilio-signing
           AZURE_SIGN_PROFILE        e.g. spacesyntax-public
           AZURE_SIGN_DLIB           path to Azure.CodeSigning.Dlib.dll
         Requires `az login` (or AZURE_CLIENT_ID / AZURE_TENANT_ID / AZURE_CLIENT_SECRET in CI).

      2. Traditional PFX certificate:
         Pass -PfxPath <file.pfx> -PfxPassword <password>

.EXAMPLE
    pwsh -File tools\sign-windows.ps1 -Files app\build\windows\x64\runner\Release\SpaceSyntaxApp.exe,app\build\windows\x64\runner\Release\ss_ffi.dll
#>
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Files,

    [string]$Endpoint = $env:AZURE_SIGN_ENDPOINT,
    [string]$AccountName = $env:AZURE_SIGN_ACCOUNT,
    [string]$CertProfile = $env:AZURE_SIGN_PROFILE,
    [string]$DlibPath = $env:AZURE_SIGN_DLIB,

    [string]$PfxPath = $env:WIN_CERT_PFX,
    [string]$PfxPassword = $env:WIN_CERT_PASSWORD
)

$ErrorActionPreference = 'Stop'

# Locate Windows SDK signtool.exe (x64)
$SignTool = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin" -Recurse -Filter "signtool.exe" -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\x64\\' } |
    Sort-Object FullName -Descending |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $SignTool) {
    throw "signtool.exe not found. Install the Windows 10/11 SDK via Visual Studio Build Tools."
}

foreach ($f in $Files) {
    if (-not (Test-Path $f)) { throw "File to sign not found: $f" }
}

if ($Endpoint -and $AccountName -and $CertProfile) {
    if (-not $DlibPath) {
        $DlibPath = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\TrustedSigning", "$env:USERPROFILE\.nuget\packages\microsoft.trusted.signing.client" -Recurse -Filter "Azure.CodeSigning.Dlib.dll" -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match '\\x64\\' } |
            Sort-Object FullName -Descending |
            Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $DlibPath -or -not (Test-Path $DlibPath)) {
        throw "Azure.CodeSigning.Dlib.dll not found. Install Microsoft.Trusted.Signing.Client NuGet package or set AZURE_SIGN_DLIB."
    }

    $MetaFile = Join-Path $env:TEMP "azure-trusted-signing-metadata.json"
    $MetaJson = @{
        Endpoint = $Endpoint
        CodeSigningAccountName = $AccountName
        CertificateProfileName = $CertProfile
    } | ConvertTo-Json
    [System.IO.File]::WriteAllText($MetaFile, $MetaJson, (New-Object System.Text.UTF8Encoding($false)))

    try {
        Write-Host "== Signing $($Files.Count) file(s) with Azure Trusted Signing ($AccountName / $CertProfile)"
        & $SignTool sign /v /debug /fd SHA256 /tr "http://timestamp.acs.microsoft.com" /td SHA256 /dlib $DlibPath /dmdf $MetaFile @Files
        if ($LASTEXITCODE -ne 0) { throw "signtool sign (Azure Trusted Signing) failed with exit code $LASTEXITCODE" }
    } finally {
        Remove-Item $MetaFile -Force -ErrorAction SilentlyContinue
    }
} elseif ($PfxPath) {
    if (-not (Test-Path $PfxPath)) { throw "PFX file not found: $PfxPath" }
    Write-Host "== Signing $($Files.Count) file(s) with PFX certificate"
    $ArgsList = @('sign', '/v', '/fd', 'SHA256', '/tr', 'http://timestamp.digicert.com', '/td', 'SHA256', '/f', $PfxPath)
    if ($PfxPassword) { $ArgsList += @('/p', $PfxPassword) }
    $ArgsList += $Files
    & $SignTool @ArgsList
    if ($LASTEXITCODE -ne 0) { throw "signtool sign (PFX) failed with exit code $LASTEXITCODE" }
} else {
    throw "No signing credentials configured. Set AZURE_SIGN_ENDPOINT, AZURE_SIGN_ACCOUNT, and AZURE_SIGN_PROFILE (or pass -PfxPath)."
}

Write-Host "== Verifying Authenticode signatures"
& $SignTool verify /pa /v @Files
if ($LASTEXITCODE -ne 0) { throw "signtool verify failed with exit code $LASTEXITCODE" }
Write-Host "   All $($Files.Count) file(s) signed and verified."
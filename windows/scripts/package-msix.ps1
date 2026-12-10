<#
.SYNOPSIS
    Build the CybNFC WinUI app as a single-project MSIX (unsigned by default) into dist/windows,
    and optionally code-sign it.

.DESCRIPTION
    Runs on Windows only (the WinUI XAML compiler, MakePRI and MakeAppx are Windows tools). For each
    platform it stamps the MSIX identity into Package.appxmanifest, builds a self-contained MSIX with
    the Windows App SDK bundled (so it sideloads without a separate runtime), copies it to
    dist/windows/CybNFC-<version>-<platform>.msix, then restores the manifest.

    CI builds UNSIGNED: an unsigned MSIX cannot be installed, only inspected. The release is signed
    locally — see SIGNING. The committed manifest Publisher must equal the signing certificate's
    Subject, or Windows rejects the package with a publisher mismatch; set CYBNFC_MSIX_PUBLISHER (and
    the matching repo variable in the workflow) to that Subject so the CI artifact is ready to sign.

.PARAMETER Version
    Marketing version (major.minor.patch). Default: <Version> from windows/Directory.Build.props.

.PARAMETER Platforms
    x64 (default) and/or arm64.

.PARAMETER Sign
    Sign each MSIX after building. Uses CYBNFC_SIGN_THUMBPRINT (a code-signing certificate already in
    Cert:\CurrentUser\My or Cert:\LocalMachine\My), or -Thumbprint. Timestamp server:
    CYBNFC_TIMESTAMP_URL (default http://timestamp.digicert.com).

.PARAMETER Thumbprint
    SHA-1 thumbprint of the signing certificate, overriding CYBNFC_SIGN_THUMBPRINT.

.PARAMETER DotNet
    Path to dotnet.exe. Default: dotnet on PATH.

.EXAMPLE
    # CI: unsigned artifact for the release
    pwsh windows/scripts/package-msix.ps1 -Platforms x64

.EXAMPLE
    # Locally, sign as eSemnBun and re-upload the signed MSIX to the release
    $env:CYBNFC_MSIX_PUBLISHER = (Get-Item Cert:\CurrentUser\My\<thumbprint>).Subject
    pwsh windows/scripts/package-msix.ps1 -Platforms x64 -Sign -Thumbprint <thumbprint>
    gh release upload v1.0.0 dist/windows/CybNFC-1.0.0-x64.msix --clobber
#>
[CmdletBinding()]
param(
    [string] $Version,
    [ValidateSet('x64', 'arm64')]
    [string[]] $Platforms = @('x64'),
    [switch] $Sign,
    [string] $Thumbprint,
    [string] $DotNet = 'dotnet'
)

$ErrorActionPreference = 'Stop'
# $IsWindows is defined on PowerShell 6+; on Windows PowerShell 5.1 it is absent (and we are on Windows).
if ((Test-Path variable:IsWindows) -and -not $IsWindows) { throw 'package-msix.ps1 runs on Windows only (WinUI, MakePRI, MakeAppx).' }

$WindowsDir = Split-Path -Parent $PSScriptRoot
$Project = Join-Path $WindowsDir 'src/CybNfc.App/CybNfc.App.csproj'
$Manifest = Join-Path $WindowsDir 'src/CybNfc.App/Package.appxmanifest'
$Dist = Join-Path (Split-Path -Parent $WindowsDir) 'dist/windows'
New-Item -ItemType Directory -Force -Path $Dist | Out-Null

if (-not $Version) {
    $props = Get-Content (Join-Path $WindowsDir 'Directory.Build.props') -Raw
    if ($props -match '<Version>([^<]+)</Version>') { $Version = $Matches[1] }
    else { throw 'No -Version and no <Version> in Directory.Build.props' }
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version must be major.minor.patch, got '$Version'" }
$MsixVersion = "$Version.0"

# MSIX identity (overridable so CI can match the local signing certificate's Subject).
$Name = if ($env:CYBNFC_MSIX_IDENTITY) { $env:CYBNFC_MSIX_IDENTITY } else { 'NicolaeGhimbovschi.CybNFC' }
$Publisher = if ($env:CYBNFC_MSIX_PUBLISHER) { $env:CYBNFC_MSIX_PUBLISHER } else { 'CN=eSemnBun' }
$PublisherDisplay = if ($env:CYBNFC_MSIX_PUBLISHER_DISPLAY_NAME) { $env:CYBNFC_MSIX_PUBLISHER_DISPLAY_NAME } else { 'Nicolae Ghimbovschi' }

if ($Sign) {
    if (-not $Thumbprint) { $Thumbprint = $env:CYBNFC_SIGN_THUMBPRINT }
    if (-not $Thumbprint) { throw '-Sign needs -Thumbprint or CYBNFC_SIGN_THUMBPRINT' }
    $Thumbprint = $Thumbprint -replace '[^0-9A-Fa-f]', ''
    $signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending | Select-Object -First 1
    if (-not $signtool) {
        $signtool = Get-ChildItem "$env:USERPROFILE\.nuget\packages\microsoft.windows.sdk.buildtools" -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending | Select-Object -First 1
    }
    if (-not $signtool) { throw 'signtool.exe not found (install the Windows SDK or restore Microsoft.Windows.SDK.BuildTools)' }
    $tsUrl = if ($env:CYBNFC_TIMESTAMP_URL) { $env:CYBNFC_TIMESTAMP_URL } else { 'http://timestamp.digicert.com' }
}

Write-Host "CybNFC $Version  platforms: $($Platforms -join ', ')  publisher: $Publisher  signing: $(if ($Sign) {'yes'} else {'no (unsigned)'})"

$original = Get-Content $Manifest -Raw
$built = @()
try {
    [xml] $xml = $original
    $ns = $xml.Package.NamespaceURI
    $xml.Package.Identity.Name = $Name
    $xml.Package.Identity.Publisher = $Publisher
    $xml.Package.Identity.Version = $MsixVersion
    $xml.Package.Properties.PublisherDisplayName = $PublisherDisplay
    $xml.Save($Manifest)

    foreach ($plat in $Platforms) {
        $rid = "win-$plat"
        Write-Host "`n== $rid : MSIX" -ForegroundColor Cyan
        $out = Join-Path $WindowsDir "artifacts/msix/$rid"
        if (Test-Path $out) { Remove-Item $out -Recurse -Force }
        & $DotNet publish $Project -c Release -r $rid --self-contained `
            -p:WindowsPackageType=MSIX -p:GenerateAppxPackageOnBuild=true -p:AppxPackageSigningEnabled=false `
            -p:AppxBundle=Never -p:UapAppxPackageBuildMode=SideloadOnly `
            "-p:Version=$Version" "-p:AppxPackageDir=$out/"
        if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed for $rid" }

        $pkg = Get-ChildItem $out -Recurse -Filter *.msix | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $pkg) { throw "No .msix produced under $out" }
        $dest = Join-Path $Dist "CybNFC-$Version-$plat.msix"
        Copy-Item $pkg.FullName $dest -Force

        if ($Sign) {
            & $signtool.FullName sign /fd SHA256 /sha1 $Thumbprint /tr $tsUrl /td SHA256 $dest
            if ($LASTEXITCODE -ne 0) { throw "signtool failed for $dest" }
        }
        $built += $dest
        Write-Host "  -> $dest"
    }
}
finally {
    Set-Content $Manifest $original -NoNewline
}

# SHA-256 sidecar so the download can be verified.
$sums = $built | ForEach-Object { "{0}  {1}" -f (Get-FileHash $_ -Algorithm SHA256).Hash.ToLower(), (Split-Path $_ -Leaf) }
$sums | Set-Content (Join-Path $Dist 'SHA256SUMS.txt')
Write-Host "`nDone. Artifacts in $Dist" -ForegroundColor Green
$built | ForEach-Object { Write-Host "  $_" }

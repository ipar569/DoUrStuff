# Packs build/windows/x64/runner/Release as an MSIX and signs it.
#
# -Thumbprint names a code-signing certificate, with its private key, in the
# current user's certificate store; its subject must be the publisher in
# windows/msix/AppxManifest.xml. No password is asked for or read here, and
# there is no other certificate to fall back on: without one, only -Unsigned
# (for a look at the package, not installable) makes a file.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Output,
    [string]$Thumbprint,
    [switch]$Unsigned,
    # For the upgrade check only; otherwise the version is pubspec.yaml's.
    [string]$Version
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$release = Join-Path $root 'build/windows/x64/runner/Release'
if (!(Test-Path (Join-Path $release 'dourstuff.exe'))) { throw 'Build the Windows release first' }
if (!(Test-Path (Join-Path $release 'vcruntime140.dll'))) { throw 'The build lacks the Visual C++ runtime' }

$manifest = New-Object System.Xml.XmlDocument
$manifest.Load((Join-Path $root 'windows/msix/AppxManifest.xml'))
$identity = $manifest.Package.Identity
if (!$Version) {
    $match = Select-String -Path (Join-Path $root 'pubspec.yaml') -Pattern '^version: (\d+\.\d+\.\d+)\+(\d+)\s*$'
    if (!$match) { throw 'pubspec.yaml has no version' }
    $Version = $match.Matches[0].Groups[1].Value + '.' + $match.Matches[0].Groups[2].Value
}
$identity.Version = $Version

if (!$Unsigned) {
    if (!$Thumbprint) { throw 'Signing needs -Thumbprint, a certificate in Cert:\CurrentUser\My' }
    $certificate = Get-Item "Cert:\CurrentUser\My\$Thumbprint" -ErrorAction SilentlyContinue
    if (!$certificate -or !$certificate.HasPrivateKey) { throw 'No such certificate with a private key' }
    if ($certificate.Subject -ne $identity.Publisher) {
        throw "The certificate's subject is not $($identity.Publisher)"
    }
    if ($certificate.NotAfter -lt (Get-Date)) { throw 'The certificate has expired' }
}

function Find-SdkTool($name) {
    $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin'
    $found = Get-ChildItem "$kits/10.*/x64/$name" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
    if (!$found) { throw "$name not found: install the Windows SDK" }
    $found.FullName
}

$stage = Join-Path ([IO.Path]::GetTempPath()) ('dourstuff-msix-' + [guid]::NewGuid())
New-Item -ItemType Directory $stage, (Join-Path $stage 'Assets') | Out-Null
try {
    Copy-Item "$release/*" $stage -Recurse
    # Leftovers of the linker are not part of the app.
    Get-ChildItem $stage -Recurse -Include *.pdb, *.lib, *.exp, *.ilk | Remove-Item
    $manifest.Save((Join-Path $stage 'AppxManifest.xml'))

    Add-Type -AssemblyName System.Drawing
    $icon = New-Object System.Drawing.Icon((Join-Path $root 'windows/runner/resources/app_icon.ico'), 256, 256)
    $source = $icon.ToBitmap()
    foreach ($logo in @{ StoreLogo = 50; Square150x150Logo = 150; Square44x44Logo = 44 }.GetEnumerator()) {
        $image = New-Object System.Drawing.Bitmap($logo.Value, $logo.Value)
        $canvas = [System.Drawing.Graphics]::FromImage($image)
        $canvas.InterpolationMode = 'HighQualityBicubic'
        $canvas.DrawImage($source, 0, 0, $logo.Value, $logo.Value)
        $image.Save((Join-Path $stage "Assets/$($logo.Key).png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $canvas.Dispose(); $image.Dispose()
    }
    $source.Dispose(); $icon.Dispose()

    New-Item -ItemType Directory (Split-Path $Output) -Force | Out-Null
    if (Test-Path $Output) { Remove-Item $Output }
    $log = & (Find-SdkTool makeappx.exe) pack /d $stage /p $Output 2>&1
    if ($LASTEXITCODE) { $log | Select-Object -Last 10 | Write-Output; throw 'makeappx failed' }
    if (!$Unsigned) {
        $signtool = Find-SdkTool signtool.exe
        & $signtool sign /fd SHA256 /sha1 $Thumbprint $Output
        if ($LASTEXITCODE) { Remove-Item $Output; throw 'Signing failed' }
        if ((Get-AuthenticodeSignature $Output).SignerCertificate.Thumbprint -ne $Thumbprint) {
            throw 'The package carries another signature'
        }
    }
    Write-Output "Packed version $Version$(if ($Unsigned) { ', unsigned' })"
} finally {
    Remove-Item $stage -Recurse -Force
}

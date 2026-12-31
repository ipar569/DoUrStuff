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
    # The frame of 256 pixels is a PNG, which System.Drawing.Icon does not
    # find; it is the last one in the file.
    $iconFile = Join-Path $root 'windows/runner/resources/app_icon.ico'
    $bytes = [IO.File]::ReadAllBytes($iconFile)
    $entry = 6 + 16 * ([BitConverter]::ToUInt16($bytes, 4) - 1)
    $large = New-Object System.IO.MemoryStream(
        $bytes, [BitConverter]::ToInt32($bytes, $entry + 12), [BitConverter]::ToInt32($bytes, $entry + 8))
    # File name to size of the image and of the icon in it.
    $images = @{ 'StoreLogo' = 50, 50; 'Square44x44Logo' = 44, 44; 'Square44x44Logo.scale-200' = 88, 88
        'Square150x150Logo' = 150, 96; 'Square150x150Logo.scale-200' = 300, 192 }
    # Without the unplated ones the taskbar shows the icon small, on a plate.
    foreach ($size in 16, 20, 24, 30, 32, 36, 40, 48, 64, 256) {
        foreach ($form in '', '_altform-unplated', '_altform-lightunplated') {
            $images["Square44x44Logo.targetsize-$size$form"] = $size, $size
        }
    }
    foreach ($logo in $images.GetEnumerator()) {
        $size, $drawn = $logo.Value
        # The frame of that size when the icon has one, else the largest.
        $frame = if ($drawn -in 16, 20, 24, 30, 32, 36, 40, 48, 64) { $drawn } else { 256 }
        $source = if ($frame -eq 256) { New-Object System.Drawing.Bitmap($large) }
            else { (New-Object System.Drawing.Icon($iconFile, $frame, $frame)).ToBitmap() }
        if ($source.Width -ne $frame) { throw "The icon has no frame of $frame pixels" }
        $image = New-Object System.Drawing.Bitmap($size, $size)
        $canvas = [System.Drawing.Graphics]::FromImage($image)
        $canvas.InterpolationMode = 'HighQualityBicubic'
        $canvas.PixelOffsetMode = 'HighQuality'
        $margin = ($size - $drawn) / 2
        $canvas.DrawImage($source, $margin, $margin, $drawn, $drawn)
        $image.Save((Join-Path $stage "Assets/$($logo.Key).png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $canvas.Dispose(); $image.Dispose(); $source.Dispose()
    }

    # The index by which Windows finds the image for a size and a theme.
    $index = Join-Path $stage 'index'
    New-Item -ItemType Directory $index | Out-Null
    Copy-Item (Join-Path $stage 'Assets') $index -Recurse
    $settings = Join-Path $stage 'priconfig.xml'
    $makepri = Find-SdkTool makepri.exe
    & $makepri createconfig /cf $settings /dq en-US /o | Out-Null
    if ($LASTEXITCODE) { throw 'makepri has no settings' }
    # One index for everything instead of one for each language and scale.
    $config = New-Object System.Xml.XmlDocument
    $config.Load($settings)
    $packaging = $config.SelectSingleNode('//packaging')
    if ($packaging) { $packaging.ParentNode.RemoveChild($packaging) | Out-Null }
    $config.Save($settings)
    & $makepri new /pr $index /cf $settings /mn (Join-Path $stage 'AppxManifest.xml') /of (Join-Path $stage 'resources.pri') /o | Out-Null
    if ($LASTEXITCODE) { throw 'makepri failed' }
    Remove-Item $index -Recurse
    Remove-Item $settings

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

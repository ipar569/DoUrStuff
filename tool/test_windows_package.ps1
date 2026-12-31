# Installs the Windows package on a CI machine and checks what only an
# installed package has: its identity, the sign-in link, data in the ordinary
# folder, and an upgrade that keeps it. The build must exist already.
#
# It trusts a throwaway certificate machine-wide, so it runs on a disposable
# CI machine only. That certificate never signs anything that is kept.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'For a disposable CI machine only' }
$work = New-Item -ItemType Directory (Join-Path $env:RUNNER_TEMP ([guid]::NewGuid()))
$pack = Join-Path $PSScriptRoot 'package_windows.ps1'
$link = 'app.dourstuff.dourstuff://auth/callback?attempt=synthetic&error=access_denied'
$tasks = Join-Path $env:APPDATA 'app.dourstuff\dourstuff\profiles\guest\tasks.sqlite'

function Wait-Until($what, [scriptblock]$condition) {
    foreach ($i in 1..60) { if (& $condition) { return }; Start-Sleep -Milliseconds 500 }
    throw "Timed out: $what"
}
function Assert-Fails($what, [scriptblock]$action) {
    try { & $action } catch { Write-Output "Refused as expected: $what"; return }
    throw "Not refused: $what"
}
function New-Certificate($subject) {
    New-SelfSignedCertificate -Type CodeSigningCert -Subject $subject -CertStoreLocation Cert:\CurrentUser\My
}
function Get-App { @(Get-Process dourstuff -ErrorAction SilentlyContinue) }
function Stop-App {
    Get-App | Stop-Process -Force
    Wait-Until 'the app to stop' { (Get-App).Count -eq 0 }
}

Assert-Fails 'signing without a certificate' { & $pack -Output "$work/none.msix" }
$other = New-Certificate 'CN=Somebody Else'
Assert-Fails 'signing as another publisher' { & $pack -Output "$work/other.msix" -Thumbprint $other.Thumbprint }

$certificate = New-Certificate 'CN=DoUrStuff'
& $pack -Output "$work/first.msix" -Thumbprint $certificate.Thumbprint -Version 0.0.1.1
& $pack -Output "$work/second.msix" -Thumbprint $certificate.Thumbprint -Version 0.0.1.2
Assert-Fails 'installing an untrusted signature' { Add-AppxPackage "$work/first.msix" }
Export-Certificate -Cert $certificate -FilePath "$work/publisher.cer" | Out-Null
Import-Certificate "$work/publisher.cer" -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null

if (Test-Path $tasks) { throw 'This machine already has app data' }
Add-AppxPackage "$work/first.msix"
$package = Get-AppxPackage App.DoUrStuff.DoUrStuff
if ($package.Version -ne '0.0.1.1') { throw 'The package is not installed' }

# The browser's link starts the installed app; a second one goes to the same
# window and starts no second app.
Start-Process $link
Wait-Until 'the app to start from the link' { (Get-App).Count -eq 1 -and (Get-App)[0].MainWindowHandle -ne 0 }
$app = (Get-App)[0]
if (!$app.Path.StartsWith($package.InstallLocation)) { throw 'Another executable handled the link' }
Wait-Until 'the task file in the ordinary folder' { Test-Path $tasks }
$private = Join-Path $env:LOCALAPPDATA "Packages/$($package.PackageFamilyName)/LocalCache/Roaming/app.dourstuff"
if (Test-Path $private) { throw 'The package keeps task data in a private folder' }
Start-Process $link
Start-Sleep -Seconds 5
if ((Get-App).Count -ne 1 -or (Get-App)[0].Id -ne $app.Id) { throw 'A second link started a second app' }
Stop-App

$before = (Get-Item $tasks).CreationTimeUtc
Add-AppxPackage "$work/second.msix"
if ((Get-AppxPackage App.DoUrStuff.DoUrStuff).Version -ne '0.0.1.2') { throw 'Not upgraded' }
Start-Process "shell:AppsFolder\$($package.PackageFamilyName)!App"
Wait-Until 'the upgraded app to start' { (Get-App).Count -eq 1 -and (Get-App)[0].MainWindowHandle -ne 0 }
Start-Sleep -Seconds 3
if ((Get-App).Count -ne 1) { throw 'The upgraded app did not keep running' }

# An ordinary second start shows the window already open.
Add-Type -Namespace Native -Name Window -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
'@
$app = (Get-App)[0]
$window = $app.MainWindowHandle
[Native.Window]::ShowWindow($window, 6) | Out-Null
Wait-Until 'the window to be minimized' { [Native.Window]::IsIconic($window) }
Start-Process "shell:AppsFolder\$($package.PackageFamilyName)!App"
Wait-Until 'a second start to show the open window' { ![Native.Window]::IsIconic($window) }
Wait-Until 'the second process to end' { (Get-App).Count -eq 1 }
if ((Get-App)[0].Id -ne $app.Id) { throw 'A second start replaced the open app' }

# Started while the first one closes, it takes its place.
$app.CloseMainWindow() | Out-Null
Start-Process "shell:AppsFolder\$($package.PackageFamilyName)!App"
Wait-Until 'a start during closing to open the app' {
    (Get-App).Count -eq 1 -and (Get-App)[0].Id -ne $app.Id -and (Get-App)[0].MainWindowHandle -ne 0
}
Stop-App
Get-AppxPackage App.DoUrStuff.DoUrStuff | Remove-AppxPackage
if (!(Test-Path $tasks) -or (Get-Item $tasks).CreationTimeUtc -ne $before) { throw 'The task file was not kept' }
Write-Output 'Package checks passed'

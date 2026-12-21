# Runs the synthetic reminder probe (tool/reminder_probe.dart, already built
# as the Release runner) against the real Windows notification service:
# schedule two reminders, complete both tasks, then turn reminders off.
# It checks the app's records and what Windows reports as scheduled; it cannot
# see whether a toast was displayed.
$ErrorActionPreference = 'Stop'
$root = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$fixture = New-Item -ItemType Directory -Path (Join-Path $root ([guid]::NewGuid()))
$exe = Resolve-Path build/windows/x64/runner/Release/dourstuff.exe
$expected = @{ schedule = 2; complete = 0; off = 0 }
foreach ($phase in 'schedule', 'complete', 'off') {
    Set-Content -LiteralPath (Join-Path $fixture mode) -NoNewline -Value $phase
    $process = Start-Process $exe -ArgumentList ('"{0}"' -f $fixture.FullName) -PassThru -WindowStyle Hidden
    $exited = $process.WaitForExit(60000)
    $resultPath = Join-Path $fixture "result-$phase.json"
    $text = $null
    if (Test-Path -LiteralPath $resultPath) {
        $text = Get-Content -LiteralPath $resultPath -Raw
        Write-Output $text
    }
    if (!$exited) { $process.Kill(); throw "Timed out in $phase" }
    if ($process.ExitCode -ne 0) { throw "Failed $phase" }
    $result = $text | ConvertFrom-Json
    $status = $result.status
    if ($status.failed) { throw "Notification service call failed in $phase" }
    if ($status.scheduled -ne $expected[$phase]) { throw "Unexpected count in $phase" }
    if ($status.enabled -ne ($phase -ne 'off')) { throw "Unexpected enabled state in $phase" }
    if ($phase -ne 'schedule' -and @($result.registrations).Count -ne 0) {
        throw "Registrations left after $phase"
    }
    if ($result.os_pending -ne $expected[$phase]) { throw "Windows holds an unexpected count in $phase" }
}
Remove-Item -LiteralPath $fixture -Recurse -Force
Write-Output 'Reminder probe passed'

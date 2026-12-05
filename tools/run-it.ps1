# P0 device integration run against a fresh synthetic IT book.
#  1. Creates .local/it/run-<timestamp>/ with a new database and random synthetic credentials.
#  2. Starts the reporting service for that book on 127.0.0.1:47321 and waits for /readyz.
#  3. Verifies the dedicated emulator, maps only port 47321 with `adb reverse`, runs the device test.
#  4. Removes the mapping and stops only the service process this script started.
param(
    [string]$Serial = 'emulator-5590',
    [string]$Flutter = 'C:\Users\chand\develop\expenseflow-flutter-3.50.1\ready\bin\flutter.bat',
    [string]$Adb = 'C:\Users\chand\Documents\Codex\android-sdk\platform-tools\adb.exe',
    [string]$NodeDir = 'E:\New repos for portfolio\Retail apps\.tools\node-v24.15.0-win-x64',
    [int]$Port = 47321,
    [switch]$Capture
)
# Native tools write progress to stderr; failures are detected from exit codes instead.
$ErrorActionPreference = 'Continue'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$node = Join-Path $NodeDir 'node.exe'

$avd = (& $Adb -s $Serial emu avd name | Select-Object -First 1).Trim()
if ($avd -ne 'RetailPulse_RPA_API35') { throw "Refusing to run on $Serial ($avd); expected RetailPulse_RPA_API35." }
$probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$probe.ExclusiveAddressUse = $true
try { $probe.Start() }
catch { throw "Port $Port is in use." }
finally { $probe.Stop() }

$run = Join-Path '.local\it' ("run-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$env:RETAILPULSE_ENV = 'it'
$env:RETAILPULSE_DB = Join-Path $run 'reporting.sqlite'
$env:RETAILPULSE_PORT = "$Port"
& $node tools/operator.ts it-setup
if ($LASTEXITCODE -ne 0) { throw 'IT book setup failed.' }
$credentials = Get-Content (Join-Path $run 'credentials.json') -Raw | ConvertFrom-Json

$service = Start-Process -FilePath $node -ArgumentList 'server/main.ts' -PassThru -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $run 'service.log') -RedirectStandardError (Join-Path $run 'service.err')
try {
    $deadline = (Get-Date).AddSeconds(30)
    do {
        try { $ready = (Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:$Port/readyz" -TimeoutSec 2).StatusCode -eq 200 }
        catch { $ready = $false }
    } until ($ready -or (Get-Date) -gt $deadline -or $service.HasExited)
    if (-not $ready) { throw 'The IT service did not become ready.' }

    & $Adb -s $Serial reverse "tcp:$Port" "tcp:$Port" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not map port $Port on $Serial." }
    & $Flutter test integration_test/report_flow_test.dart `
        -d $Serial `
        "--dart-define=RP_IT_CAPTURE=$($Capture.IsPresent.ToString().ToLowerInvariant())" `
        "--dart-define=RP_API_BASE=http://127.0.0.1:$Port" `
        "--dart-define=RP_IT_OWNER_PASSWORD=$($credentials.owner.password)" `
        "--dart-define=RP_IT_MANAGER_PASSWORD=$($credentials.manager.password)" `
        "--dart-define=RP_IT_VIEWER_PASSWORD=$($credentials.viewer.password)" *> (Join-Path $run 'drive.log')
    $result = $LASTEXITCODE
    Write-Output "IT book: $run; device test exit code: $result"
    if ($result -ne 0) { throw "Integration test failed; see $run\drive.log." }
}
finally {
    & $Adb -s $Serial reverse --remove "tcp:$Port" | Out-Null
    if (-not $service.HasExited) { Stop-Process -Id $service.Id }
}

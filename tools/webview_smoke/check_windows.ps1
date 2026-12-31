# Closes the app's window with a web view open, as someone reading an email
# preview does, and fails unless the app exits cleanly. Run on Windows, after
#   flutter build windows --release -t tools/webview_smoke/main.dart
param([string]$Exe = "build\windows\x64\runner\Release\InvoiceNinja.exe")
$ErrorActionPreference = 'Stop'

# No "stopped working" dialog to hold a crashed process open.
$wer = 'HKCU:\Software\Microsoft\Windows\Windows Error Reporting'
New-Item -Path $wer -Force | Out-Null
Set-ItemProperty -Path $wer -Name DontShowUI -Value 1 -Type DWord

$reports = Join-Path $env:LOCALAPPDATA 'InvoiceNinja\hangs'
$log = Join-Path $env:TEMP 'webview-smoke.log'
$env:NINJA_WEBVIEW_SMOKE_LOG = $log

function Fail([string]$why) {
  Write-Host "::error::$why"
  if (Test-Path $log) { Get-Content $log | Write-Host }
  Get-ChildItem $reports -Filter 'crash-*.json' -ErrorAction SilentlyContinue |
    ForEach-Object { Get-Content $_.FullName -Raw | Write-Host }
  if ($app -and -not $app.HasExited) { $app.Kill() }
  exit 1
}

foreach ($run in 1..3) {
  Remove-Item $log -ErrorAction SilentlyContinue
  Get-ChildItem $reports -Filter 'crash-*' -ErrorAction SilentlyContinue | Remove-Item
  $app = Start-Process -FilePath (Resolve-Path $Exe) -PassThru
  # Or its exit code is never known.
  $null = $app.Handle

  $ready = $false
  for ($i = 0; $i -lt 240 -and -not $ready; $i++) {
    if ($app.HasExited) { Fail ("It died before the page loaded: 0x{0:X8}" -f $app.ExitCode) }
    $lines = @(if (Test-Path $log) { Get-Content $log })
    if ($lines -contains 'NO WEB VIEW') { Fail 'WebView2 did not start on this machine' }
    $ready = $lines -contains 'READY'
    Start-Sleep -Milliseconds 250
  }
  if (-not $ready) { Fail 'The page never loaded' }
  # Long enough to be drawing it.
  Start-Sleep -Seconds 2

  $app.Refresh()
  if (-not $app.CloseMainWindow()) { Fail 'It has no window to close' }
  if (-not $app.WaitForExit(60000)) { Fail 'It did not exit within a minute' }
  if ($app.ExitCode -ne 0) {
    Fail ("Closed with a web view open, it exited with 0x{0:X8}" -f $app.ExitCode)
  }
  if (Get-ChildItem $reports -Filter 'crash-*' -ErrorAction SilentlyContinue) {
    Fail 'It exited with 0 and left a crash report'
  }
  Write-Host "ok: closed cleanly with a web view open ($run of 3)"
}

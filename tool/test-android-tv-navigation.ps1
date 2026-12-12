# Run against a dedicated TV emulator with the regular development APK.
# Both launches restart the test process. Never reinstall or clear its data.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidatePattern('^emulator-[0-9]+$')][string]$DeviceId
)
$ErrorActionPreference = 'Stop'
$package = 'dev.bilisail.bilisail.test'

function Invoke-TelevisionAdb([string[]]$Arguments) {
  $result = & adb -s $DeviceId @Arguments
  if ($LASTEXITCODE -ne 0) { throw "ADB failed on $DeviceId." }
  return $result
}

function Read-TelevisionTree {
  # Keep the hierarchy in memory. It can contain private user content.
  $text = (Invoke-TelevisionAdb @('exec-out', 'uiautomator', 'dump', '/dev/tty')) -join ''
  if ($text -notmatch '(?s)<hierarchy.*?</hierarchy>') { return }
  [xml]$tree = $Matches[0]
  return $tree
}

function Wait-TelevisionControl([string]$Label, [switch]$Focused) {
  $deadline = [DateTime]::UtcNow.AddSeconds(16)
  do {
    $tree = Read-TelevisionTree
    if ($tree) {
      foreach ($node in $tree.SelectNodes('//node')) {
        if ($node.package -cne $package -or $node.enabled -ne 'true') { continue }
        if ($Focused -and $node.focused -ne 'true') { continue }
        if (($node.'content-desc' -split '\r?\n')[0] -ceq $Label) { return }
      }
    }
    Start-Sleep -Milliseconds 250
  } while ([DateTime]::UtcNow -lt $deadline)
  throw "TV control unavailable: $Label (focus required: $Focused). No confirmation sent."
}

function Send-TelevisionKeys([string[]]$Keys) {
  foreach ($key in $Keys) {
    Invoke-TelevisionAdb @('shell', 'input', 'keyevent', $key) | Out-Null
    Start-Sleep -Milliseconds 280
  }
}

$features = Invoke-TelevisionAdb @('shell', 'pm', 'list', 'features')
if ($features -cnotcontains 'feature:android.software.leanback') {
  throw 'Select a TV emulator with Leanback support.'
}
foreach ($entry in 'LAUNCHER', 'LEANBACK_LAUNCHER') {
  $category = "android.intent.category.$entry"
  $intent = @('-a', 'android.intent.action.MAIN', '-c', $category)
  $matchesForEntry = @(Invoke-TelevisionAdb (@('shell', 'cmd', 'package', 'query-activities',
    '--brief', '--components') + $intent + @('-p', $package)))
  if ($matchesForEntry.Count -ne 1 -or !$matchesForEntry[0].StartsWith("$package/")) {
    throw "Expected one development component for $entry."
  }
  $component = $matchesForEntry[0].Trim()
  $result = Invoke-TelevisionAdb (@('shell', 'am', 'start', '-S', '-W', '-n', $component) + $intent)
  if ($result -notcontains 'Status: ok') { throw "Failed to start $entry." }
  Wait-TelevisionControl '首页'
  Write-Output "$entry started $component."
}
Send-TelevisionKeys @('DPAD_LEFT')
Wait-TelevisionControl '首页' -Focused
Send-TelevisionKeys (@('DPAD_DOWN') * 6)
Wait-TelevisionControl '下载' -Focused
Send-TelevisionKeys @('DPAD_CENTER')
Wait-TelevisionControl '刷新下载' -Focused
Wait-TelevisionControl '已完成'
Send-TelevisionKeys @('DPAD_RIGHT')
Wait-TelevisionControl '下载设置' -Focused
Send-TelevisionKeys @('DPAD_CENTER')
Wait-TelevisionControl '取消' -Focused
Send-TelevisionKeys @('BACK')
Wait-TelevisionControl '下载设置' -Focused
Send-TelevisionKeys @('BACK')
Wait-TelevisionControl '推荐'
Send-TelevisionKeys @('DPAD_LEFT')
Wait-TelevisionControl '首页' -Focused
Write-Output 'TV navigation passed: both launchers, downloads, safe dialog focus and return.'

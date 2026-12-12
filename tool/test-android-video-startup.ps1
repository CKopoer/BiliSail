param(
  [Parameter(Mandatory)][string]$DeviceId,
  [switch]$AllowStartupFlash,
  [switch]$SkipMuxBuild,
  [ValidatePattern('^[a-z0-9][a-z0-9_-]*$')]
  [string]$OutputName = 'android-video-startup',
  [ValidateSet('android-arm64', 'android-armv7', 'android-x64')]
  [string]$Target = 'android-arm64'
)
$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'android-development.ps1')
$platform = Get-AndroidTarget $Target
if ($Target -ne 'android-arm64') { $OutputName += "-$($platform.buildName)" }
$output = Join-Path $repoRoot ('build/validation/' + $OutputName)

$normalApk = Join-Path $repoRoot "build/development/$Target/BiliSail-test-$($platform.buildName)-release.apk"
$previousSdk = $env:ANDROID_HOME
$previousOutput = $env:STARTUP_OUTPUT
$power = $null
$server = $null
$port = $null
$reversed = $false
$fixtureInstalled = $false
Push-Location $repoRoot
try {
  $env:ANDROID_HOME = Get-AndroidDevelopmentSdk
  & adb -s $DeviceId get-state
  if ($LASTEXITCODE -ne 0) { throw 'The selected Android device is unavailable.' }
  New-Item -ItemType Directory -Force -Path $output | Out-Null
  # Always preserve a fresh ordinary Release before installing a fixture entry.
  & (Join-Path $PSScriptRoot 'build-android-development.ps1') -Target $Target -Mode Release -SkipMuxBuild:$SkipMuxBuild
  $restoreApk = Join-Path $output 'ordinary-release.apk'
  Copy-Item -LiteralPath $normalApk -Destination $restoreApk
  $normalIdentity = Confirm-AndroidDevelopmentApk $restoreApk 'Release' $Target
  Confirm-AndroidDevelopmentDevice $DeviceId $normalIdentity
  $expectedCert = Confirm-AndroidDevelopmentSigning $restoreApk
  $installedPath = (& adb -s $DeviceId shell pm path $AndroidDevelopmentPackageId) |
    Where-Object { $_ -match '^package:.*base\.apk$' } | Select-Object -First 1
  if ($installedPath) {
    $installedApk = Join-Path $output 'installed-before.apk'
    & adb -s $DeviceId pull $installedPath.Substring(8).Trim() $installedApk
    if ($LASTEXITCODE -ne 0) { throw 'Could not verify the installed test APK.' }
    $installedCert = Confirm-AndroidApkSigning $installedApk ([pscustomobject]@{ Signing = 'temporary-debug-key' })
    if ($installedCert -cne $expectedCert) { throw 'Installed signing identity differs. Preserve the installed application and data.' }
  }
  $serverState = Join-Path $output 'server.json'
  if (Test-Path -LiteralPath $serverState) { Remove-Item -LiteralPath $serverState }
  $python = (Get-Command python -ErrorAction Stop).Source
  $serverScript = Join-Path $PSScriptRoot 'validation/android_dolby_vision_server.py'
  $server = Start-Process -FilePath $python -ArgumentList @('"' + $serverScript + '"', '--device', $DeviceId, '--output', '"' + $output + '"') -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $output 'server.log') -RedirectStandardError (Join-Path $output 'server-errors.log')
  $waiting = [Diagnostics.Stopwatch]::StartNew()
  while (!(Test-Path -LiteralPath $serverState)) {
    if ($server.HasExited -or $waiting.Elapsed.TotalSeconds -gt 10) { throw 'Local fixture server failed to start.' }
    Start-Sleep -Milliseconds 100
  }
  $port = (Get-Content -LiteralPath $serverState -Raw | ConvertFrom-Json).port
  $buildArgs = @('build', 'apk', '--profile', '--target-platform', $platform.flutterTarget, '--split-per-abi',
    '--target', 'integration_test/android_video_startup_test.dart', $AndroidDevelopmentBuildArgument,
    "--dart-define=BILISAIL_RELEASE_VERSION=$(Get-AndroidDevelopmentVersion)",
    "--dart-define=EXPECTED_POINTER_SIZE=$([int]$platform.elfClass * 4)",
    "--dart-define=STARTUP_FIXTURE_BASE=http://127.0.0.1:$port",
    "--dart-define=ALLOW_STARTUP_FLASH=$($AllowStartupFlash.IsPresent.ToString().ToLowerInvariant())")
  & flutter @buildArgs
  if ($LASTEXITCODE -ne 0) { throw 'Video startup test APK build failed.' }
  $apk = Join-Path $output 'video-startup-profile.apk'
  Copy-Item -LiteralPath "build/app/outputs/flutter-apk/app-$($platform.abi)-profile.apk" -Destination $apk
  & python (Join-Path $PSScriptRoot 'verify-android-apk.py') --apk $apk --sdk $env:ANDROID_HOME --target $Target --mode profile --check-staging
  if ($LASTEXITCODE -ne 0) { throw 'Invalid native libraries in startup test APK.' }
  $cert = Confirm-AndroidApkSigning $apk ([pscustomobject]@{ Signing = 'temporary-debug-key' })
  if ($cert -cne $expectedCert) { throw 'Test and ordinary APK signatures differ.' }
  $testIdentity = Confirm-AndroidDevelopmentApk $apk 'Profile' $Target
  if ($testIdentity.VersionCode -ne $normalIdentity.VersionCode -or $testIdentity.VersionName -cne $normalIdentity.VersionName) {
    throw 'Test and preserved ordinary APK versions differ. Installation was cancelled.'
  }
  $testIdentity | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output 'test-identity.json')
  (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash.ToLowerInvariant() | Set-Content -LiteralPath "$apk.sha256"
  $power = (& adb -s $DeviceId shell settings get global stay_on_while_plugged_in).Trim()
  @{ Device = $DeviceId; StayOnWhilePluggedIn = $power } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output 'device-state-before.json')
  & adb -s $DeviceId shell svc power stayon usb
  & adb -s $DeviceId shell input keyevent KEYCODE_WAKEUP
  & adb -s $DeviceId reverse --no-rebind "tcp:$port" "tcp:$port"
  if ($LASTEXITCODE -ne 0) { throw 'Could not establish the local fixture tunnel.' }
  $reversed = $true
  Install-AndroidDevelopmentApk $DeviceId $apk 'Profile' $Target
  $fixtureInstalled = $true
  $env:STARTUP_OUTPUT = $output
  & flutter drive --profile --no-pub --keep-app-running -d $DeviceId --driver tool/validation/video_startup_driver.dart --use-application-binary $apk
  $testExit = $LASTEXITCODE
  $testProcess = (& adb -s $DeviceId shell pidof $AndroidDevelopmentPackageId).Trim()
  if ($testProcess -match '^\d+$') {
    & adb -s $DeviceId logcat -d "--pid=$testProcess" -v threadtime > (Join-Path $output 'device-logcat.log')
  }
  if ($testExit -ne 0) { throw "Video startup validation failed (exit $testExit); inspect results.json." }
} finally {
  try {
    if ($fixtureInstalled) {
      Install-AndroidDevelopmentApk $DeviceId $restoreApk 'Release' $Target
      & adb -s $DeviceId shell am force-stop $AndroidDevelopmentPackageId
      & adb -s $DeviceId shell am start -n "$AndroidDevelopmentPackageId/dev.bilisail.bilisail.MainActivity"
      if ($LASTEXITCODE -ne 0) { throw 'Ordinary Release restoration launch failed.' }
    }
  } finally {
    try {
      if ($reversed) { & adb -s $DeviceId reverse --remove "tcp:$port" }
      if ($null -ne $power) {
        $currentPower = @(& adb -s $DeviceId shell settings get global stay_on_while_plugged_in) -join ''
        if ($currentPower.Trim() -eq '2') {
          if ($power -eq 'null') { & adb -s $DeviceId shell settings delete global stay_on_while_plugged_in }
          else { & adb -s $DeviceId shell settings put global stay_on_while_plugged_in $power }
        }
      }
    } finally {
      if ($null -ne $server -and !$server.HasExited) { Stop-Process -Id $server.Id -ErrorAction SilentlyContinue }
      $env:ANDROID_HOME = $previousSdk
      $env:STARTUP_OUTPUT = $previousOutput
      Pop-Location
    }
  }
}

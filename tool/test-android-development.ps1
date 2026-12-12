$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'android-development.ps1')
$checks = 0
function Assert-DevelopmentCheck([bool]$Condition, [string]$Message) {
  if (!$Condition) { throw $Message }
  $script:checks++
}
function Assert-DevelopmentRejected([scriptblock]$Action, [string]$Expected) {
  $message = $null
  try { $null = & $Action } catch { $message = $_.Exception.Message }
  Assert-DevelopmentCheck ($message -and $message.Contains($Expected)) "Expected '$Expected', got '$message'."
}
$valid = @(
  "package: name='dev.bilisail.bilisail.test' versionCode='12104' versionName='1.2.1'"
  "application-label:'BiliSail 测试版'"
  "sdkVersion:'24'"
  "native-code: 'arm64-v8a'"
) -join "`n"
$identity = ConvertFrom-AndroidDevelopmentBadging $valid
Assert-DevelopmentCheck ($identity.PackageId -ceq $AndroidDevelopmentPackageId -and $identity.VersionCode -eq 12104 -and
  $identity.MinSdk -eq 24 -and $identity.Abi -ceq 'arm64-v8a') 'Incorrect development APK identity.'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging ($valid.Replace('.test', '')) } 'must use'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging ($valid.Replace('.test', '.primaryswitch')) } 'must use'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging ($valid.Replace('BiliSail 测试版', 'BiliSail')) } 'must be named'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging ($valid + "`napplication-debuggable") } 'debuggable'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging 'not an APK report' } 'must use'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging ($valid.Replace('24', '?')) } 'minSdk'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging ($valid + " 'armeabi-v7a'") } 'only arm64-v8a'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging $valid Release android-armv7 } 'only armeabi-v7a'
Assert-DevelopmentRejected { ConvertFrom-AndroidDevelopmentBadging $valid Release android-x64 } 'only x86_64'
Assert-DevelopmentCheck ((Get-AndroidTarget 'android-x64').developmentOnly -eq $true) 'x64 must remain a development target.'
Assert-DevelopmentRejected { Get-AndroidTarget 'android-arm' } 'Unsupported Android target'
$null = ConvertFrom-AndroidDevelopmentBadging ($valid + "`napplication-debuggable") 'Debug'
$checks++

# Exercise the real build and install entry points with fake tools and tiny ZIPs.
$root = Join-Path ([IO.Path]::GetTempPath()) "bilisail-development-$([guid]::NewGuid().ToString('N'))"
$tools = Join-Path $root 'tool'
$build = Join-Path $tools 'build-android-development.ps1'
$previousSdk = $env:ANDROID_HOME
$previousExit = $global:LASTEXITCODE
$fixture = @{
  Certificate = 'a' * 64; VerifyResult = 0; DeviceApi = '28'; DeviceAbis = 'arm64-v8a,armeabi-v7a'
  InstallResult = 0; Calls = [Collections.Generic.List[string]]::new()
}
function flutter {
  $fixture.Flutter = $args -join ' '
  $global:LASTEXITCODE = 0
}
function python {
  $fixture.Verifier = $args -join ' '
  $global:LASTEXITCODE = $fixture.VerifyResult
}
function adb {
  $line = $args -join ' '
  $fixture.Calls.Add($line)
  $global:LASTEXITCODE = 0
  switch -Wildcard ($line) {
    '-s mock get-state' { return 'device' }
    '-s mock shell getprop ro.build.version.sdk' { return $fixture.DeviceApi }
    '-s mock shell getprop ro.product.cpu.abilist' { return $fixture.DeviceAbis }
    '-s mock shell getconf PAGE_SIZE' { return '4096' }
    '-s mock install -r *' { $global:LASTEXITCODE = $fixture.InstallResult; return }
    '-s mock shell settings get global stay_on_while_plugged_in' { return '2' }
    '-s mock shell settings put global stay_on_while_plugged_in 2' { return }
    '-s mock shell svc power stayon usb' { return }
    '-s mock shell input keyevent KEYCODE_WAKEUP' { return }
    '-s mock shell am start -n dev.bilisail.bilisail.test/dev.bilisail.bilisail.MainActivity' { return }
    default { throw "Unexpected device operation: $line" }
  }
}
function New-DevelopmentFixture([string]$Abi, [string]$Mode, [string[]]$Entries) {
  $fixture.Report = $valid.Replace('arm64-v8a', $Abi)
  $path = Join-Path $root "build/app/outputs/flutter-apk/app-$Abi-$Mode.apk"
  $stream = [IO.File]::Create($path)
  try {
    $zip = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
    try { foreach ($name in $Entries) { $null = $zip.CreateEntry($name) } }
    finally { $zip.Dispose() }
  } finally { $stream.Dispose() }
}
try {
  $env:ANDROID_HOME = Join-Path $root 'mock sdk'
  New-Item -ItemType Directory -Force -Path $tools, (Join-Path $root 'build/app/outputs/flutter-apk') | Out-Null
  foreach ($file in @('android-development.ps1', 'build-android-development.ps1', 'android-targets.ps1',
      'android-targets.json', 'android-version.ps1')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $tools
  }
  Set-Content -LiteralPath (Join-Path $root 'pubspec.yaml') -Value 'version: 1.2.1+4'
  Set-Content -LiteralPath (Join-Path $tools 'build-download-mux.ps1') -Value 'param($Target) $fixture.Mux = $Target'
  Set-Content -LiteralPath (Join-Path $tools 'android-signing.ps1') -Value 'function Confirm-AndroidApkSigning { $fixture.Certificate }'
  @'
function Confirm-AndroidMediaNotificationResources {}
function Get-AndroidDevelopmentAapt { return 'Invoke-FixtureAapt' }
function Invoke-FixtureAapt { $global:LASTEXITCODE = 0; return $fixture.Report }
'@ | Set-Content -LiteralPath (Join-Path $tools 'android-media-notification.ps1')

  foreach ($case in @(
    @{ Args = @{}; Target = 'android-arm64'; Name = 'arm64'; Abi = 'arm64-v8a'; Flutter = 'android-arm64'; Mode = 'release' }
    @{ Args = @{Target='android-armv7'}; Target = 'android-armv7'; Name = 'armv7'; Abi = 'armeabi-v7a'; Flutter = 'android-arm'; Mode = 'release' }
    @{ Args = @{Target='android-armv7';Mode='Debug'}; Target = 'android-armv7'; Name = 'armv7'; Abi = 'armeabi-v7a'; Flutter = 'android-arm'; Mode = 'debug' }
    @{ Args = @{Target='android-x64'}; Target = 'android-x64'; Name = 'x64'; Abi = 'x86_64'; Flutter = 'android-x64'; Mode = 'release' }
    @{ Args = @{Target='android-x64';Mode='Debug'}; Target = 'android-x64'; Name = 'x64'; Abi = 'x86_64'; Flutter = 'android-x64'; Mode = 'debug' }
    @{ Args = @{Target='android-x64';Mode='Profile'}; Target = 'android-x64'; Name = 'x64'; Abi = 'x86_64'; Flutter = 'android-x64'; Mode = 'profile' }
    @{ Args = @{Mode='Profile'}; Target = 'android-arm64'; Name = 'arm64'; Abi = 'arm64-v8a'; Flutter = 'android-arm64'; Mode = 'profile' }
  )) {
    $options = $case.Args
    $abi = $case.Abi
    $mode = $case.Mode
    $target = $case.Target
    $entry = if ($mode -eq 'debug') { 'assets/flutter_assets/kernel_blob.bin' } else { "lib/$abi/libapp.so" }
    New-DevelopmentFixture $abi $mode @("lib/$abi/libflutter.so", $entry)
    if ($target -ne 'android-arm64' -and $mode -eq 'release') {
      $fixture.Certificate = 'b' * 64
      Assert-DevelopmentRejected { & $build @options } 'signing identity changed'
      $fixture.Certificate = 'a' * 64
    }
    $null = & $build @options
    $package = Join-Path $root "build/development/$target/BiliSail-test-$($case.Name)-$mode.apk"
    $metadata = Get-Content -LiteralPath "$package.json" -Raw | ConvertFrom-Json
    $apk = Join-Path $root "build/app/outputs/flutter-apk/app-$abi-$mode.apk"
    $verifier = Join-Path $tools 'verify-android-apk.py'
    Assert-DevelopmentCheck ($fixture.Mux -ceq $target -and $fixture.Flutter -ceq
      "build apk --$mode --target-platform $($case.Flutter) --split-per-abi --target lib/main.dart $AndroidDevelopmentBuildArgument --dart-define=BILISAIL_RELEASE_VERSION=1.2.1+4") "Incorrect build arguments for $target $mode."
    Assert-DevelopmentCheck ($fixture.Verifier -ceq "$verifier --apk $apk --target $target --sdk $env:ANDROID_HOME --mode $mode --check-staging") 'Incorrect verifier invocation.'
    Assert-DevelopmentCheck ($metadata.Abi -ceq $abi -and $metadata.Target -ceq $target -and $metadata.VersionCode -eq 12104 -and
      $metadata.Sha256 -eq (Get-FileHash -LiteralPath $apk).Hash -and
      (Get-Content -LiteralPath "$package.sha256" -Raw).Trim() -ceq $metadata.Sha256) "Invalid $target $mode metadata."
  }
  Assert-DevelopmentCheck ($fixture.Calls.Count -eq 0) 'Build-only mode touched the device.'
  Assert-DevelopmentRejected { & $build -Install } 'explicit -DeviceId'
  New-DevelopmentFixture arm64-v8a release @('lib/arm64-v8a/libapp.so')
  $fixture.DeviceAbis = 'armeabi-v7a'
  Assert-DevelopmentRejected { & $build -Install -DeviceId mock } 'does not include arm64-v8a'
  New-DevelopmentFixture x86_64 release @('lib/x86_64/libapp.so')
  Assert-DevelopmentRejected { & $build -Target android-x64 -Install -DeviceId mock } 'does not include x86_64'
  $arm32 = @{Target='android-armv7'; DeviceId='mock'; Install=$true}
  $release = Join-Path $root 'build/development/android-armv7/BiliSail-test-armv7-release.apk'
  $preservedHash = (Get-FileHash -LiteralPath $release).Hash
  New-DevelopmentFixture armeabi-v7a release @('lib/arm64-v8a/libapp.so', 'lib/armeabi-v7a/libapp.so')
  Assert-DevelopmentRejected { & $build @arm32 } 'unexpected ABIs'
  New-DevelopmentFixture armeabi-v7a release @('lib/armeabi-v7a/libapp.so', 'assets/flutter_assets/kernel_blob.bin')
  Assert-DevelopmentRejected { & $build @arm32 } 'AOT application'
  New-DevelopmentFixture armeabi-v7a release @('lib/armeabi-v7a/libapp.so')
  $fixture.Report = $fixture.Report.Replace('12104', '13104')
  Assert-DevelopmentRejected { & $build @arm32 } 'version does not match'
  $fixture.Report = $fixture.Report.Replace('13104', '12104')
  $fixture.VerifyResult = 1
  Assert-DevelopmentRejected { & $build @arm32 } 'native verification failed'
  Assert-DevelopmentCheck ((Get-FileHash -LiteralPath $release).Hash -ceq $preservedHash) 'Failed verification overwrote a restorable APK.'
  $fixture.VerifyResult = 0
  $fixture.DeviceApi = '23'
  Assert-DevelopmentRejected { & $build @arm32 } 'below APK minSdk'
  $fixture.DeviceApi = ''
  Assert-DevelopmentRejected { & $build @arm32 } 'Cannot read device API'
  $fixture.DeviceApi = '31'
  $fixture.Report = $fixture.Report.Replace("sdkVersion:'24'", "sdkVersion:'32'")
  Assert-DevelopmentRejected { & $build @arm32 } 'below APK minSdk 32'
  $fixture.Report = $fixture.Report.Replace("sdkVersion:'32'", "sdkVersion:'24'")
  $fixture.DeviceAbis = 'arm64-v8a,armeabi-v7a-extra'
  Assert-DevelopmentRejected { & $build @arm32 } 'does not include armeabi-v7a'
  $fixture.DeviceAbis = ''
  Assert-DevelopmentRejected { & $build @arm32 } 'Cannot read device ABI'
  Assert-DevelopmentCheck (!($fixture.Calls -match 'install|stayon|start -n')) 'Failed preflight changed device state.'
  $fixture.DeviceAbis = 'armeabi-v7a'
  $fixture.InstallResult = 1
  Assert-DevelopmentRejected { & $build @arm32 } 'Preserve installed data'
  Assert-DevelopmentCheck (@($fixture.Calls -match 'install').Count -eq 1 -and $fixture.Calls[-1] -ceq "-s mock install -r $release") 'Installation was retried or used unsafe flags.'
  $fixture.InstallResult = 0
  $fixture.DeviceApi = '24'
  $fixture.DeviceAbis = 'arm64-v8a,armeabi-v7a'
  Set-Content -LiteralPath (Join-Path $root 'pubspec.yaml') -Value 'version: 1.2.1+0'
  $fixture.Report = $fixture.Report.Replace('12104', '12100')
  $result = & $build @arm32 3>&1
  Assert-DevelopmentCheck ($fixture.Flutter.Contains('--dart-define=BILISAIL_RELEASE_VERSION=1.2.1+0')) 'Build number zero was normalized.'
  Assert-DevelopmentCheck (($result -match 'below API 28') -and @($fixture.Calls -match 'start -n').Count -eq 1) 'API 24 comparison install must warn and launch.'
  $fixture.DeviceApi = '36'
  $fixture.DeviceAbis = 'x86_64,x86'
  New-DevelopmentFixture x86_64 release @('lib/x86_64/libapp.so')
  $fixture.Report = $fixture.Report.Replace('12104', '12100')
  $null = & $build -Target android-x64 -Install -DeviceId mock
  $emulator = Join-Path $root 'build/development/android-x64/BiliSail-test-x64-release.apk'
  Assert-DevelopmentCheck ($fixture.Calls.Contains("-s mock install -r $emulator")) 'Incorrect x64 installation path.'
} finally {
  $global:LASTEXITCODE = $previousExit
  [Environment]::SetEnvironmentVariable('ANDROID_HOME', $previousSdk)
  if ((Split-Path $root -Parent) -eq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -and
      (Split-Path $root -Leaf) -cmatch '^bilisail-development-[a-f0-9]{32}$') {
    Remove-Item -LiteralPath $root -Recurse -Force
  }
}
Write-Output "Android development build and install checks passed: $checks"

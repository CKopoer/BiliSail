. (Join-Path $PSScriptRoot 'android-targets.ps1')
. (Join-Path $PSScriptRoot 'android-signing.ps1')
. (Join-Path $PSScriptRoot 'android-version.ps1')

# Local device validation must use this identity across every build mode.
$AndroidDevelopmentPackageId = 'dev.bilisail.bilisail.test'
$AndroidDevelopmentDisplayName = 'BiliSail 测试版'
$AndroidDevelopmentBuildArgument = '--android-project-arg=bilisailDevelopmentBuild=true'

function Get-AndroidDevelopmentSdk {
  if ($env:ANDROID_HOME) { return $env:ANDROID_HOME }
  if ($env:ANDROID_SDK_ROOT) { return $env:ANDROID_SDK_ROOT }
  $adb = (Get-Command adb -ErrorAction Stop).Source
  return Split-Path (Split-Path $adb)
}

function Get-AndroidDevelopmentAapt {
  $sdk = Get-AndroidDevelopmentSdk
  $name = if ($IsWindows) { 'aapt.exe' } else { 'aapt' }
  $tool = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Directory |
    Sort-Object { $_.Name -as [version] } -Descending |
    ForEach-Object { Join-Path $_.FullName $name } |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
    Select-Object -First 1
  if (!$tool) { throw 'Android SDK aapt is required to verify the development identity.' }
  return $tool
}

function Get-AndroidDevelopmentVersion {
  $pubspec = Join-Path $PSScriptRoot '../pubspec.yaml'
  return (Select-String -LiteralPath $pubspec -Pattern '^version:\s*(\S+)\s*$').Matches.Groups[1].Value
}

function ConvertFrom-AndroidDevelopmentBadging(
  [string]$Report, [string]$Mode = 'Release', [string]$Target = 'android-arm64'
) {
  $entry = [regex]::Match($Report, "(?m)^package: name='([^']+)' versionCode='([0-9]+)' versionName='([^']+)'")
  if (!$entry.Success -or $entry.Groups[1].Value -cne $AndroidDevelopmentPackageId) {
    throw "Development APK must use $AndroidDevelopmentPackageId. Installation was cancelled."
  }
  $label = [regex]::Match($Report, "(?m)^application-label:'([^']+)'\r?$")
  if (!$label.Success -or $label.Groups[1].Value -cne $AndroidDevelopmentDisplayName) {
    throw "Development APK must be named $AndroidDevelopmentDisplayName."
  }
  if ($Mode -eq 'Release' -and $Report -match '(?m)^application-debuggable\s*$') {
    throw 'The development Release APK must not be debuggable.'
  }
  $minSdk = [regex]::Match($Report, "(?m)^sdkVersion:'([1-9][0-9]*)'\r?$")
  if (!$minSdk.Success) { throw 'Cannot determine development APK minSdk.' }
  $abi = (Get-AndroidTarget $Target).abi
  $native = [regex]::Matches($Report, "(?m)^native-code:[ \t]*(.*)$")
  if ($native.Count -ne 1 -or $native[0].Groups[1].Value.Trim() -cne "'$abi'") {
    throw "Development APK must contain only $abi."
  }
  return [pscustomobject]@{
    PackageId = $entry.Groups[1].Value
    VersionCode = [int]$entry.Groups[2].Value
    VersionName = $entry.Groups[3].Value
    DisplayName = $label.Groups[1].Value
    MinSdk = [int]$minSdk.Groups[1].Value
    Abi = $abi
  }
}

function Confirm-AndroidDevelopmentApk(
  [string]$Package, [string]$Mode = 'Release', [string]$Target = 'android-arm64'
) {
  $aapt = Get-AndroidDevelopmentAapt
  $report = & $aapt dump badging $Package
  if ($LASTEXITCODE -ne 0) { throw 'Could not inspect the development APK.' }
  $identity = ConvertFrom-AndroidDevelopmentBadging ($report -join [Environment]::NewLine) $Mode $Target
  $version = Get-AndroidDevelopmentVersion
  if ($identity.VersionCode -ne (Get-AndroidVersionCode $version) -or $identity.VersionName -cne $version.Split('+')[0]) {
    throw 'Development APK version does not match pubspec.yaml.'
  }
  $archive = [System.IO.Compression.ZipFile]::OpenRead((Convert-Path -LiteralPath $Package))
  try {
    $abis = @($archive.Entries.FullName | Where-Object { $_ -match '^lib/' } |
      ForEach-Object { $_.Split('/')[1] } | Sort-Object -Unique)
    if ($abis.Count -ne 1 -or $abis[0] -cne $identity.Abi) { throw 'Development APK has unexpected ABIs.' }
    if ($Mode -eq 'Release' -and
        (!$archive.GetEntry("lib/$($identity.Abi)/libapp.so") -or $archive.GetEntry('assets/flutter_assets/kernel_blob.bin'))) {
      throw 'Development Release must contain an AOT application, not a debug kernel.'
    }
  } finally { $archive.Dispose() }
  return $identity
}

function Confirm-AndroidDevelopmentSigning([string]$Package, [switch]$AllowFirstBuild) {
  $previousSdk = $env:ANDROID_HOME
  try {
    $env:ANDROID_HOME = Get-AndroidDevelopmentSdk
    $certificate = Confirm-AndroidApkSigning $Package ([pscustomobject]@{ Signing = 'temporary-debug-key' })
  } finally {
    [Environment]::SetEnvironmentVariable('ANDROID_HOME', $previousSdk)
  }
  # All local splits share one identity, including the emulator-only x64 build.
  $root = Join-Path $PSScriptRoot '../build/development'
  $found = $false
  foreach ($target in @('android-arm64', 'android-armv7', 'android-x64')) {
    $pin = Join-Path $root "$target/signing-certificate.sha256"
    if (!(Test-Path -LiteralPath $pin)) { continue }
    $found = $true
    if ((Get-Content -LiteralPath $pin -Raw).Trim() -cne $certificate) {
      throw 'Development signing identity changed. Preserve the old key and installed data.'
    }
  }
  if (!$found -and !$AllowFirstBuild) { throw 'Build a normal development APK before installation.' }
  return $certificate
}

function Confirm-AndroidDevelopmentDevice([string]$DeviceId, $Identity) {
  if ([string]::IsNullOrWhiteSpace($DeviceId)) { throw 'Installation requires an explicit device ID.' }
  $sdk = (& adb -s $DeviceId shell getprop ro.build.version.sdk | Out-String).Trim()
  if ($LASTEXITCODE -ne 0 -or $sdk -cnotmatch '^[1-9][0-9]*$') { throw 'Cannot read device API level.' }
  $abis = (& adb -s $DeviceId shell getprop ro.product.cpu.abilist | Out-String).Trim()
  if ($LASTEXITCODE -ne 0 -or !$abis) { throw 'Cannot read device ABI list.' }
  if ([int]$sdk -lt $Identity.MinSdk) { throw "Device API $sdk is below APK minSdk $($Identity.MinSdk)." }
  if ($Identity.Abi -cnotin ($abis -split '\s*,\s*')) {
    throw "Device ABI list ($abis) does not include $($Identity.Abi)."
  }
  if ([int]$sdk -lt 28) {
    Write-Warning "API $sdk is a comparison device only. Native playback libraries may fail at startup below API 28."
  }
  # Some vendor builds omit getconf. A missing measurement is not evidence of 16 KB support.
  $pageSize = (& adb -s $DeviceId shell getconf PAGE_SIZE | Out-String).Trim()
  if ($LASTEXITCODE -ne 0 -or $pageSize -cnotmatch '^[1-9][0-9]*$') { $pageSize = 'unknown' }
  Write-Host "Android device API $sdk, supported ABIs: $abis, PAGE_SIZE: $pageSize"
}

function Install-AndroidDevelopmentApk(
  [string]$DeviceId, [string]$Package, [string]$Mode = 'Release', [string]$Target = 'android-arm64'
) {
  $identity = Confirm-AndroidDevelopmentApk $Package $Mode $Target
  $null = Confirm-AndroidDevelopmentSigning $Package
  Confirm-AndroidDevelopmentDevice $DeviceId $identity
  & adb -s $DeviceId install -r $Package
  if ($LASTEXITCODE -ne 0) {
    throw 'Development APK install failed. Preserve installed data; do not uninstall or clear data automatically.'
  }
}

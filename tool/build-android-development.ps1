param(
  [ValidateSet('Release', 'Profile', 'Debug')]
  [string]$Mode = 'Release',
  [switch]$Install,
  [string]$DeviceId,
  [switch]$SkipMuxBuild,
  [ValidateSet('android-arm64', 'android-armv7', 'android-x64')]
  [string]$Target = 'android-arm64'
)
$ErrorActionPreference = 'Stop'
$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'android-development.ps1')
. (Join-Path $PSScriptRoot 'android-media-notification.ps1')
if ($Install -and [string]::IsNullOrWhiteSpace($DeviceId)) { throw '-Install requires an explicit -DeviceId.' }
$platform = Get-AndroidTarget $Target

Push-Location $repoRoot
$previousSdk = $env:ANDROID_HOME
$powerState = $null
try {
  $env:ANDROID_HOME = Get-AndroidDevelopmentSdk
  if ($Install) {
    & adb -s $DeviceId get-state
    if ($LASTEXITCODE -ne 0) { throw 'The selected Android device is not available.' }
  }
  if (!$SkipMuxBuild) { & (Join-Path $PSScriptRoot 'build-download-mux.ps1') -Target $Target }
  $version = Get-AndroidDevelopmentVersion
  $buildMode = $Mode.ToLowerInvariant()
  $buildArgs = @('build', 'apk', "--$buildMode", '--target-platform', $platform.flutterTarget, '--split-per-abi',
    '--target', 'lib/main.dart', $AndroidDevelopmentBuildArgument,
    "--dart-define=BILISAIL_RELEASE_VERSION=$version")
  # Flutter also skips plugin-registrant regeneration with --no-pub.
  # Switching Profile/Debug to Release must remove dev-only native plugins.
  & flutter @buildArgs
  if ($LASTEXITCODE -ne 0) { throw 'Development APK build failed.' }

  $apk = Join-Path $repoRoot "build/app/outputs/flutter-apk/app-$($platform.abi)-$buildMode.apk"
  $identity = Confirm-AndroidDevelopmentApk $apk $Mode $Target
  Confirm-AndroidMediaNotificationResources $apk (Get-AndroidDevelopmentAapt)
  $certificate = Confirm-AndroidDevelopmentSigning $apk -AllowFirstBuild
  & python (Join-Path $PSScriptRoot 'verify-android-apk.py') --apk $apk --target $Target --sdk $env:ANDROID_HOME --mode $buildMode --check-staging
  if ($LASTEXITCODE -ne 0) { throw 'Development APK native verification failed.' }

  # Keep the previous verified APK available to restore after fixture runs.
  $output = Join-Path $repoRoot "build/development/$Target"
  New-Item -ItemType Directory -Force -Path $output | Out-Null
  $package = Join-Path $output "BiliSail-test-$($platform.buildName)-$buildMode.apk"
  Copy-Item -LiteralPath $apk -Destination $package
  $pin = Join-Path $output 'signing-certificate.sha256'
  Set-Content -LiteralPath $pin -Value $certificate -Encoding utf8
  $sha256 = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash.ToLowerInvariant()
  Set-Content -LiteralPath "$package.sha256" -Value $sha256 -Encoding utf8
  [pscustomobject]@{
    PackageId = $identity.PackageId; DisplayName = $identity.DisplayName
    Version = $version; VersionCode = $identity.VersionCode; Mode = $Mode
    Target = $Target; Abi = $identity.Abi; MinSdk = $identity.MinSdk
    Signing = 'local-development-debug-key'; CertificateSha256 = $certificate; Sha256 = $sha256
  } | ConvertTo-Json | Set-Content -LiteralPath "$package.json" -Encoding utf8
  if ($Install) {
    Install-AndroidDevelopmentApk $DeviceId $package $Mode $Target
    $powerState = (& adb -s $DeviceId shell settings get global stay_on_while_plugged_in).Trim()
    & adb -s $DeviceId shell svc power stayon usb
    & adb -s $DeviceId shell input keyevent KEYCODE_WAKEUP
    & adb -s $DeviceId shell am start -n "$AndroidDevelopmentPackageId/dev.bilisail.bilisail.MainActivity"
    if ($LASTEXITCODE -ne 0) { throw 'Development APK installed but launch failed.' }
  }
  Write-Output "Development $Mode APK: $package"
} finally {
  if ($null -ne $powerState -and
      (& adb -s $DeviceId shell settings get global stay_on_while_plugged_in).Trim() -eq '2') {
    if ($powerState -eq 'null') { & adb -s $DeviceId shell settings delete global stay_on_while_plugged_in }
    else { & adb -s $DeviceId shell settings put global stay_on_while_plugged_in $powerState }
  }
  [Environment]::SetEnvironmentVariable('ANDROID_HOME', $previousSdk)
  Pop-Location
}

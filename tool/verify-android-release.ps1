[CmdletBinding()]
param(
  [Parameter(Mandatory)] [string]$Directory,
  [Parameter(Mandatory)] [string]$Version
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'android-version.ps1')
. (Join-Path $PSScriptRoot 'android-signing.ps1')
. (Join-Path $PSScriptRoot 'android-targets.ps1')

$expectedCode = Get-AndroidVersionCode $Version
$certificate = $env:ANDROID_SIGNING_CERTIFICATE_SHA256
if ($certificate -cnotmatch '^[0-9a-fA-F]{64}$') {
  throw 'Set ANDROID_SIGNING_CERTIFICATE_SHA256 before verifying Android releases.'
}
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
if (!$sdk) { throw 'Android SDK is required to verify APKs.' }
$state = @{ Signing = 'configured-keystore'; ExpectedSha256 = $certificate }
foreach ($target in 'android-arm64', 'android-armv7') {
  $prefix = Join-Path $Directory "BiliSail-$Version-$target"
  $apk = "$prefix.apk"
  $metadata = Get-Content -LiteralPath "$prefix.build-info.json" -Raw | ConvertFrom-Json
  $digest = (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($metadata.target -cne $target -or $metadata.version -cne $Version -or
      $metadata.androidVersionCode -ne $expectedCode -or $metadata.signing -cne $state.Signing -or
      $metadata.androidAbi -cne (Get-AndroidTarget $target).abi -or
      $metadata.androidApkSha256 -cne $digest -or
      $metadata.androidSigningCertificateSha256 -ne $certificate) {
    throw "Unexpected Android release metadata for $target."
  }
  Confirm-AndroidApkVersion $apk $Version | Out-Null
  Confirm-AndroidApkSigning $apk $state | Out-Null
  python (Join-Path $PSScriptRoot 'verify-android-apk.py') --target $target --sdk $sdk --apk $apk
  if ($LASTEXITCODE) { throw "Native APK inspection failed for $target." }
}

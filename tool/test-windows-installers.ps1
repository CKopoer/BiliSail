$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'windows-installers.ps1')

# MSI's three-field comparison must preserve Flutter's patch and build ordering.
$versions = @('0.3.0+0', '0.3.0+1', '0.3.0+2', '0.3.0+999', '0.3.1+0', '0.3.1+1', '0.4.0+1', '1.0.0+0', '1.0.0+1', '1.0.2+0')
$previous = [version]'0.0.0'
foreach ($version in $versions) {
  $actual = [version](Get-WindowsMsiVersion $version)
  if ($actual -le $previous) { throw "MSI upgrade ordering was lost for $version." }
  $previous = $actual
}
if ((Get-WindowsMsiVersion '255.255.65+535') -ne '255.255.65535') { throw 'MSI maximum version mapping failed.' }
foreach ($invalid in @('0.3.0', '0.3.0+-1', '0.3.0+00', '0.3.0+01', '0.3.0+1000', '256.0.0+1', '0.256.0+1', '0.3.65+536', '0.3.66+1')) {
  $rejected = $false
  try { Get-WindowsMsiVersion $invalid | Out-Null } catch { $rejected = $true }
  if (!$rejected) { throw "Invalid MSI version was accepted: $invalid" }
}
if ((Get-WindowsMsiVersion '1.0.2+0') -ne '1.0.2000') { throw 'Zero-build MSI mapping failed.' }
Write-Output 'Windows installer version checks passed.'

# Exercise the production MSI/Bundle orchestration without requiring WiX or C++.
# The release directory must contain only final packages, never native SDKs/artwork.
$testRoot = [IO.Path]::GetFullPath((Join-Path ([IO.Path]::GetTempPath()) "bilisail-installer-boundary-$([guid]::NewGuid().ToString('N'))"))
$release = Join-Path $testRoot 'release'
$staging = Join-Path $testRoot 'payload'
$work = Join-Path $testRoot 'installer-work'
try {
  New-Item -ItemType Directory -Path $release, $staging, $work -Force | Out-Null
  foreach ($required in @('bilisail.exe', 'flutter_windows.dll', 'libmpv-2.dll', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'THIRD_PARTY_NOTICES.md')) {
    $file = Join-Path $staging $required
    New-Item -ItemType Directory -Path (Split-Path $file -Parent) -Force | Out-Null
    Set-Content -LiteralPath $file -Value 'test payload'
  }
  $expectedArchitecture = 'x64'
  $script:installerHelperBuilds = 0
  $script:installerArtworkBuilds = 0
  function Build-WindowsInstallerNative([string]$WorkingDirectory, [string]$Architecture) {
    $script:installerHelperBuilds++
    if ($Architecture -cne $expectedArchitecture) { throw 'Native installer helper architecture was lost.' }
    $headers = Join-Path $WorkingDirectory 'sdk/wixtoolset.bootstrapperapplicationapi/build/native/include'
    $binary = Join-Path $WorkingDirectory 'build/Release/BiliSailInstallerUI.dll'
    New-Item -ItemType Directory -Path $headers, (Split-Path $binary -Parent) -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $headers 'BootstrapperApplicationTypes.h') -Value 'test SDK header'
    Set-Content -LiteralPath $binary -Value 'test native helper'
    return $binary
  }
  function New-WindowsInstallerArtwork([string]$Destination) {
    $script:installerArtworkBuilds++
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $Destination 'dialog.bmp') -Value 'test artwork'
  }
  function Invoke-WixCommand([string]$Wix, [string[]]$Parameters) {
    if ($Parameters[[Array]::IndexOf($Parameters, '-arch') + 1] -cne $expectedArchitecture) { throw 'WiX package architecture was lost.' }
    $helper = Join-Path $work 'installer-native/build/Release/BiliSailInstallerUI.dll'
    $artwork = Join-Path $work 'installer-artwork'
    if ("InstallerUIHelper=$helper" -cnotin $Parameters -or "InstallerArtwork=$artwork" -cnotin $Parameters) {
      throw 'WiX must consume build-only resources from installer-work.'
    }
    $destination = $Parameters[[Array]::IndexOf($Parameters, '-o') + 1]
    if ($destination.EndsWith('.msi')) {
      [xml]$template = Get-Content -LiteralPath $Parameters[1] -Raw
      $media = $template.Wix.Package.MediaTemplate
      if ($media.CompressionLevel -cne 'high' -or $media.MaximumUncompressedMediaSize -ne '32' -or
          $media.EmbedCab -cne 'yes' -or $Parameters[[Array]::IndexOf($Parameters, '-ct') + 1] -ne '4') {
        throw "Expected high compression with four workers and embedded cabinets for $expectedArchitecture."
      }
    }
    Set-Content -LiteralPath $destination -Value 'test installer'
  }
  $msi = Join-Path $release 'BiliSail-1.2.6+0-windows-x64.msi'
  $resources = Initialize-WindowsInstallerResources $work 'x64'
  New-WindowsMsi 'test-wix' $staging $msi '1.2.6+0' $work -Resources $resources
  New-WindowsBundle 'test-wix' $msi (Join-Path $work 'unsigned-setup.exe') '1.2.6+0' -Resources $resources
  if ($script:installerHelperBuilds -ne 1 -or $script:installerArtworkBuilds -ne 1) {
    throw 'MSI and EXE did not reuse their prepared native helper and artwork.'
  }
  $entries = @(Get-ChildItem -LiteralPath $release -Force)
  if ($entries.Count -ne 1 -or $entries[0].FullName -ne $msi -or $entries[0].PSIsContainer) {
    throw 'Installer build-only files leaked into the release directory.'
  }
  foreach ($required in @('installer-native/build/Release/BiliSailInstallerUI.dll', 'installer-artwork/dialog.bmp', 'unsigned-setup.exe')) {
    if (!(Test-Path -LiteralPath (Join-Path $work $required) -PathType Leaf)) { throw "Missing build-only file: $required" }
  }
  if (!(Test-Path -LiteralPath (Join-Path $staging 'data/licenses/wix/installer-ui/BootstrapperApplicationTypes.h') -PathType Leaf)) {
    throw 'Moving build files must preserve the SDK header supplied with the adapted UI source.'
  }
  Remove-Item -LiteralPath (Join-Path $staging 'vcruntime140_1.dll')
  $rejected = $false
  try { New-WindowsMsi 'test-wix' $staging (Join-Path $work 'missing-runtime.msi') '1.2.6+0' $work 'x64' }
  catch { $rejected = $_.Exception.Message -eq 'Windows payload is missing vcruntime140_1.dll.' }
  if (!$rejected) { throw 'x64 MSI accepted a missing exception-handling runtime.' }
  $expectedArchitecture = 'arm64'
  $armMsi = Join-Path $release 'BiliSail-1.2.6+0-windows-arm64.msi'
  $rejected = $false
  try { New-WindowsMsi 'test-wix' $staging $armMsi '1.2.6+0' $work 'arm64' -Resources $resources }
  catch { $rejected = $_.Exception.Message -eq 'Installer resource architecture mismatch.' }
  if (!$rejected) { throw 'ARM64 MSI accepted x64 installer resources.' }
  $resources = Initialize-WindowsInstallerResources $work 'arm64'
  New-WindowsMsi 'test-wix' $staging $armMsi '1.2.6+0' $work 'arm64' -Resources $resources
  New-WindowsBundle 'test-wix' $armMsi (Join-Path $work 'unsigned-arm64-setup.exe') '1.2.6+0' 'arm64' -Resources $resources
  if ($script:installerHelperBuilds -ne 2 -or $script:installerArtworkBuilds -ne 2) { throw 'ARM64 installer resources were rebuilt.' }
  if (@(Get-ChildItem -LiteralPath $release -Directory).Count -or !(Test-Path -LiteralPath $armMsi)) {
    throw 'ARM64 installer packaging violated the release boundary.'
  }
  Write-Output 'Windows installer release-directory boundary checks passed.'

  # Exercise the real process boundary on Linux CI too, with fake native tools.
  Copy-Item (Join-Path $PSScriptRoot 'windows-build.ps1'), (Join-Path $PSScriptRoot 'build-stage.ps1') -Destination $testRoot
  @'
function Initialize-WindowsInstallerTools($Directory) {
  if ($env:MSIX_CERTIFICATE_BASE64 -or $env:MSIX_CERTIFICATE_PASSWORD) { throw 'Installer inherited signing credentials.' }
  Write-Host 'Preparing test tools'
  return (Join-Path $Directory 'wix.exe')
}
function Initialize-WindowsInstallerResources($Directory, $Arch) {
  if ($Arch -eq 'arm64') { throw 'Simulated installer failure' }
  return @{ Architecture = $Arch; Helper = 'test.dll' }
}
'@ | Set-Content -LiteralPath (Join-Path $testRoot 'windows-installers.ps1')
  . (Join-Path $testRoot 'windows-build.ps1')
  . (Join-Path $testRoot 'build-stage.ps1')
  $saved = @{}
  foreach ($key in 'MSIX_CERTIFICATE_BASE64', 'MSIX_CERTIFICATE_PASSWORD', 'GITHUB_ACTIONS', 'CMAKE_BUILD_PARALLEL_LEVEL') {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key)
  }
  try {
    $env:MSIX_CERTIFICATE_BASE64 = 'test-certificate'
    $env:MSIX_CERTIFICATE_PASSWORD = 'test-password'
    $env:GITHUB_ACTIONS = 'true'
    $env:CMAKE_BUILD_PARALLEL_LEVEL = $null
    $prepared = Invoke-WindowsApplicationBuild $work 'x64' {
      if ($env:MSIX_CERTIFICATE_BASE64 -or $env:MSIX_CERTIFICATE_PASSWORD -or $env:CMAKE_BUILD_PARALLEL_LEVEL -ne '2') {
        throw 'Unexpected Flutter build environment.'
      }
    }
    if ($prepared.Wix -ne (Join-Path $work 'tools/wix.exe') -or $prepared.Resources -isnot [System.Collections.IDictionary] -or
        $prepared.Resources.Helper -ne 'test.dll' -or $script:BuildStageTimings.Count -ne 3) {
      throw 'Lost background installer resources or timings.'
    }
    foreach ($failure in 'installer', 'app') {
      $rejected = $false
      try {
        Invoke-WindowsApplicationBuild $work 'arm64' {
          if ($failure -eq 'app') { throw 'Simulated app failure' }
        }
      } catch { $rejected = $_.Exception.Message -like "*Simulated $failure failure*" }
      if (!$rejected -or $env:CMAKE_BUILD_PARALLEL_LEVEL -or $env:MSIX_CERTIFICATE_BASE64 -ne 'test-certificate' -or
          $env:MSIX_CERTIFICATE_PASSWORD -ne 'test-password') { throw "Failed to propagate $failure error or restore environment." }
    }
    Write-Output 'Windows installer background preparation checks passed.'
  } finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
  }
} finally {
  if (Test-Path -LiteralPath $testRoot) {
    if ((Resolve-Path -LiteralPath $testRoot).Path -ne $testRoot) { throw 'Unexpected installer test cleanup path.' }
    Remove-Item -LiteralPath $testRoot -Recurse -Force
  }
}

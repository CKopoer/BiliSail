# WiX is a build-time dependency; the native Burn UI needs no .NET on users' PCs.
$script:WindowsWixVersion = '6.0.2'
$script:WindowsPackagingRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../windows/packaging'))
. (Join-Path $PSScriptRoot 'windows-installer-artwork.ps1')
. (Join-Path $PSScriptRoot 'windows-installer-native.ps1')
. (Join-Path $PSScriptRoot 'windows-runtime.ps1')

function Get-WindowsMsiVersion([string]$Version) {
  if ($Version -cnotmatch '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\+(0|[1-9]\d*)$') {
    throw 'Version must be x.y.z+N.'
  }
  $major, $minor, $patch, $number = @($Version -split '[.+]' | ForEach-Object { [long]$_ })
  # MSI ignores a fourth field. Reserve 1000 revisions per patch so +N upgrades
  # and patch upgrades both compare correctly using its three-field version.
  if ($major -gt 255 -or $minor -gt 255 -or $number -gt 999 -or $patch -gt 65 -or ($patch * 1000 + $number) -gt 65535) {
    throw 'Windows installers require x/y <= 255, N <= 999 and z*1000+N <= 65535.'
  }
  return "$major.$minor.$($patch * 1000 + $number)"
}

function Invoke-WixCommand([string]$Wix, [string[]]$Parameters) {
  & $Wix @Parameters | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "WiX failed: $LASTEXITCODE" }
}

function Initialize-WindowsInstallerTools([string]$ToolsDirectory) {
  if (!$IsWindows) { throw 'Windows installers require a Windows host.' }
  $oldTelemetry = $env:DOTNET_CLI_TELEMETRY_OPTOUT
  try {
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    & dotnet tool install wix --version $script:WindowsWixVersion --tool-path $ToolsDirectory --source https://api.nuget.org/v3/index.json | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Could not install the pinned WiX toolset.' }
  } finally { $env:DOTNET_CLI_TELEMETRY_OPTOUT = $oldTelemetry }
  $wix = Join-Path $ToolsDirectory 'wix.exe'
  foreach ($extension in @('WixToolset.BootstrapperApplications.wixext', 'WixToolset.UI.wixext', 'WixToolset.Util.wixext')) {
    Invoke-WixCommand $wix @('extension', 'add', '-g', "$extension/$script:WindowsWixVersion")
  }
  return $wix
}

function Initialize-WindowsInstallerResources([string]$WorkingDirectory, [ValidateSet('x64', 'arm64')][string]$Architecture) {
  $native = Join-Path $WorkingDirectory 'installer-native'
  $helper = Build-WindowsInstallerNative $native $Architecture
  $artwork = Join-Path $WorkingDirectory 'installer-artwork'
  New-WindowsInstallerArtwork $artwork | Out-Null
  return @{ Architecture = $Architecture; Helper = $helper; Artwork = $artwork; NativeDirectory = $native }
}

function New-WindowsMsi([string]$Wix, [string]$Staging, [string]$Destination, [string]$Version, [string]$WorkingDirectory, [ValidateSet('x64', 'arm64')][string]$Architecture = 'x64', [System.Collections.IDictionary]$Resources = $null) {
  $requiredFiles = @('bilisail.exe', 'flutter_windows.dll', 'libmpv-2.dll', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin', 'THIRD_PARTY_NOTICES.md')
  $requiredFiles += @(Get-WindowsRuntimeRequiredFiles $Architecture)
  foreach ($required in $requiredFiles) {
    if (!(Test-Path -LiteralPath (Join-Path $Staging $required) -PathType Leaf)) { throw "Windows payload is missing $required." }
  }
  # Build before MSIX adds package identity, icons and PRI to this directory.
  if (Test-Path -LiteralPath (Join-Path $Staging 'AppxManifest.xml')) { throw 'MSI payload must be staged before MSIX packaging.' }
  # The package directory is uploaded recursively; keep build-only files outside it.
  if (!$Resources) { $Resources = Initialize-WindowsInstallerResources $WorkingDirectory $Architecture }
  if ($Resources.Architecture -cne $Architecture) { throw 'Installer resource architecture mismatch.' }
  $native = $Resources.NativeDirectory
  $helper = $Resources.Helper
  # Ship the source of the adapted WiX UI together with its file-scoped MS-RL.
  $uiSource = Join-Path $Staging 'data/licenses/wix/installer-ui'
  New-Item -ItemType Directory -Path $uiSource -Force | Out-Null
  foreach ($source in @('InstallerUI.wxs', 'InstallerBrand.wxi', 'InstallerBackground.wxi', 'BundleTheme.xml', 'Bundle.zh-CN.wxl', 'README.md')) {
    Copy-Item -LiteralPath (Join-Path $script:WindowsPackagingRoot $source) -Destination $uiSource -Force
  }
  Copy-Item -LiteralPath (Join-Path $script:WindowsPackagingRoot '../licenses/wix/LICENSE.TXT') -Destination $uiSource -Force
  Copy-Item -LiteralPath (Join-Path $script:WindowsPackagingRoot 'native') -Destination $uiSource -Recurse -Force
  foreach ($sdk in @('wixtoolset.bootstrapperapplicationapi/build/native/include', 'wixtoolset.wixstandardbootstrapperapplicationfunctionapi/lib/native/include')) {
    $headers = Join-Path $native "sdk/$sdk"
    foreach ($header in @('BootstrapperApplicationTypes.h', 'BootstrapperEngineTypes.h', 'IBootstrapperEngine.h', 'BAFunctions.h')) {
      $headerPath = Join-Path $headers $header
      if (Test-Path -LiteralPath $headerPath) { Copy-Item -LiteralPath $headerPath -Destination $uiSource -Force }
    }
  }
  $artwork = $Resources.Artwork
  Invoke-WixCommand $Wix @('build', (Join-Path $script:WindowsPackagingRoot 'Installer.wxs'), (Join-Path $script:WindowsPackagingRoot 'InstallerUI.wxs'), '-culture', 'zh-CN', '-arch', $Architecture, '-ct', '4', '-ext', "WixToolset.UI.wixext/$script:WindowsWixVersion", '-d', "InstallerUIHelper=$helper", '-d', "InstallerArtwork=$artwork", '-d', "PayloadDirectory=$Staging", '-d', "MsiVersion=$(Get-WindowsMsiVersion $Version)", '-d', "DisplayVersion=$Version", '-d', "AppIcon=$(Join-Path $script:WindowsPackagingRoot '../runner/resources/app_icon.ico')", '-pdbtype', 'none', '-o', $Destination)
}

function New-WindowsBundle([string]$Wix, [string]$Msi, [string]$Destination, [string]$Version, [ValidateSet('x64', 'arm64')][string]$Architecture = 'x64', [System.Collections.IDictionary]$Resources = $null) {
  Get-WindowsMsiVersion $Version | Out-Null
  if (!$Resources) { $Resources = Initialize-WindowsInstallerResources (Split-Path $Destination -Parent) $Architecture }
  if ($Resources.Architecture -cne $Architecture) { throw 'Installer resource architecture mismatch.' }
  $helper = $Resources.Helper
  $artwork = $Resources.Artwork
  Invoke-WixCommand $Wix @('build', (Join-Path $script:WindowsPackagingRoot 'Bundle.wxs'), '-arch', $Architecture, '-ext', "WixToolset.BootstrapperApplications.wixext/$script:WindowsWixVersion", '-ext', "WixToolset.Util.wixext/$script:WindowsWixVersion", '-d', "InstallerUIHelper=$helper", '-d', "PackagingDirectory=$script:WindowsPackagingRoot", '-d', "InstallerArtwork=$artwork", '-d', "MsiPackage=$Msi", '-d', "BundleVersion=$($Version.Replace('+', '.'))", '-d', "AppIcon=$(Join-Path $script:WindowsPackagingRoot '../runner/resources/app_icon.ico')", '-pdbtype', 'none', '-o', $Destination)
}

function Complete-WindowsBundleSigning([string]$Wix, [string]$Bundle, [string]$Destination, [string]$WorkingDirectory, [scriptblock]$SignFile) {
  $engine = Join-Path $WorkingDirectory 'bundle-engine.exe'
  Invoke-WixCommand $Wix @('burn', 'detach', $Bundle, '-engine', $engine)
  & $SignFile $engine | Out-Host
  Invoke-WixCommand $Wix @('burn', 'reattach', $Bundle, '-engine', $engine, '-o', $Destination)
  & $SignFile $Destination | Out-Host
}

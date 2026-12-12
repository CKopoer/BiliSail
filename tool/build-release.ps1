param(
  [Parameter(Mandatory)][ValidateSet('android-arm64', 'android-armv7', 'windows-x64', 'windows-arm64', 'macos-arm64', 'macos-x64', 'ios-arm64', 'linux-x64')][string]$Target,
  [Parameter(Mandatory)][string]$Version,
  [switch]$AndroidPreviewSigning
)

$ErrorActionPreference = 'Stop'
$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'android-signing.ps1')
. (Join-Path $PSScriptRoot 'android-targets.ps1')
. (Join-Path $PSScriptRoot 'android-version.ps1')
. (Join-Path $PSScriptRoot 'android-media-notification.ps1')
. (Join-Path $PSScriptRoot 'windows-installers.ps1')
. (Join-Path $PSScriptRoot 'windows-architecture.ps1')
. (Join-Path $PSScriptRoot 'windows-msix-identity.ps1')
. (Join-Path $PSScriptRoot 'macos-release-validation.ps1')
. (Join-Path $PSScriptRoot 'ios-package-validation.ps1')
. (Join-Path $PSScriptRoot 'build-dependency-command.ps1')
. (Join-Path $PSScriptRoot 'build-stage.ps1')

function Invoke-BuildCommand([string]$Executable, [string[]]$Parameters) {
  & $Executable @Parameters
  if ($LASTEXITCODE -ne 0) { throw "$Executable failed: $LASTEXITCODE" }
}

function New-SignedWindowsPackages([string]$Staging, [string]$Destination, [string]$Version, [string]$Wix, [string]$WorkingDirectory, [ValidateSet('x64', 'arm64')][string]$Architecture) {
  $msi = [System.IO.Path]::ChangeExtension($Destination, '.msi')
  $setup = [System.IO.Path]::ChangeExtension($Destination, '.exe')
  $installerResources = Invoke-BuildStage 'Windows installer helper and artwork' { Initialize-WindowsInstallerResources $WorkingDirectory $Architecture }
  Invoke-BuildStage 'Windows MSI compression' { New-WindowsMsi $Wix $Staging $msi $Version $WorkingDirectory $Architecture -Resources $installerResources }
  $sdkTool = Get-ChildItem "${env:ProgramFiles(x86)}/Windows Kits/10/bin/*/x64/makeappx.exe" |
    Sort-Object FullName -Descending | Select-Object -First 1
  if (!$sdkTool) { throw 'Windows SDK MakeAppx.exe was not found.' }
  $signTool = Join-Path $sdkTool.DirectoryName 'signtool.exe'
  $makePri = Join-Path $sdkTool.DirectoryName 'makepri.exe'
  if (!(Test-Path -LiteralPath $makePri)) { throw 'Windows SDK MakePri.exe was not found.' }
  [xml]$manifest = Get-Content 'windows/packaging/AppxManifest.xml' -Raw
  $manifest.Package.Identity.Version = $Version.Replace('+', '.')
  $manifest.Package.Identity.ProcessorArchitecture = $Architecture
  if ($Architecture -eq 'arm64') { $manifest.Package.Dependencies.TargetDeviceFamily.MinVersion = '10.0.22000.0' }
  Confirm-WindowsMsixIdentity $manifest $Version $Architecture | Out-Null
  $publisher = [string]$manifest.Package.Identity.Publisher
  $manifest.Save((Join-Path $Staging 'AppxManifest.xml'))

  # MSIX taskbar icons use manifest resources rather than the EXE's ICO.
  # Both shell themes need unplated variants, even when they share the same image.
  Add-Type -AssemblyName System.Drawing
  $assetDir = Join-Path $Staging 'Assets'
  New-Item -ItemType Directory -Path $assetDir -Force | Out-Null
  $icon = [System.Drawing.Image]::FromFile((Join-Path $repoRoot 'assets/branding/app_icon.png'))
  try {
    $targetSizes = @(16, 20, 24, 30, 32, 36, 40, 44, 48, 60, 64, 72, 80, 96, 256)
    foreach ($size in @(@(44, 50, 150) + $targetSizes | Sort-Object -Unique)) {
      $bitmap = [System.Drawing.Bitmap]::new($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
      $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
      try {
        $graphics.Clear([System.Drawing.Color]::Transparent)
        $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.DrawImage($icon, 0, 0, $size, $size)
        $filenames = @(
          if ($size -in @(44, 50, 150)) { "Logo$size.png" }
          if ($size -in $targetSizes) {
            "Logo44.targetsize-$size.png"
            "Logo44.targetsize-${size}_altform-unplated.png"
            "Logo44.targetsize-${size}_altform-lightunplated.png"
          }
        )
        foreach ($filename in $filenames) {
          $bitmap.Save((Join-Path $assetDir $filename), [System.Drawing.Imaging.ImageFormat]::Png)
        }
      } finally { $graphics.Dispose(); $bitmap.Dispose() }
    }
  } finally { $icon.Dispose() }
  # Qualified filenames alone are insufficient: the shell resolves them through PRI.
  # An explicit file list preserves the Assets/ prefix and excludes Flutter data.
  $resourceList = Join-Path $Staging 'msix-icons.resfiles'
  Get-ChildItem -LiteralPath $assetDir -File | ForEach-Object { "Assets\$($_.Name)" } |
    Set-Content -LiteralPath $resourceList -Encoding ascii
  try {
    Invoke-BuildCommand $makePri @('new', '/pr', $Staging, '/cf', (Join-Path $repoRoot 'windows/packaging/priconfig.xml'), '/mn', (Join-Path $Staging 'AppxManifest.xml'), '/of', (Join-Path $Staging 'resources.pri'), '/o') | Out-Host
  } finally { Remove-Item -LiteralPath $resourceList }
  Invoke-BuildStage 'Windows MSIX compression' { Invoke-BuildCommand $sdkTool.FullName @('pack', '/d', $Staging, '/p', $Destination, '/o') | Out-Host }
  $archive = [System.IO.Compression.ZipFile]::OpenRead($Destination)
  try {
    $reader = [System.IO.StreamReader]::new($archive.GetEntry('AppxManifest.xml').Open())
    try { [xml]$packedManifest = $reader.ReadToEnd() } finally { $reader.Dispose() }
    $script:windowsMsixIdentity = Confirm-WindowsMsixIdentity $packedManifest $Version $Architecture
    $familyName = Get-WindowsMsixFamilyName $script:windowsMsixIdentity.name $script:windowsMsixIdentity.publisher
    if ($familyName -cne 'JerryHsu.BiliSail_e5wcspfxwa6kj') { throw "Unexpected MSIX package family: $familyName" }
    $script:windowsMsixIdentity['packageFamilyName'] = $familyName
    Write-Output "Verified MSIX identity: $($script:windowsMsixIdentity | ConvertTo-Json -Compress)" | Out-Host
  } finally { $archive.Dispose() }

  $certificate = $null
  $certificateFile = $null
  $createdCertificates = @()
  try {
    if ($env:MSIX_CERTIFICATE_BASE64) {
      $certificateFile = Join-Path ([System.IO.Path]::GetTempPath()) "bilisail-$([guid]::NewGuid()).pfx"
      [System.IO.File]::WriteAllBytes($certificateFile, [Convert]::FromBase64String($env:MSIX_CERTIFICATE_BASE64))
      $password = if ($env:MSIX_CERTIFICATE_PASSWORD) {
        ConvertTo-SecureString -String $env:MSIX_CERTIFICATE_PASSWORD -AsPlainText -Force
      } else { [System.Security.SecureString]::new() }
      $existingThumbprints = @(Get-ChildItem Cert:\CurrentUser\My | ForEach-Object { $_.Thumbprint })
      $imported = @(Import-PfxCertificate -FilePath $certificateFile -Password $password -CertStoreLocation Cert:\CurrentUser\My)
      $createdCertificates = @($imported | Where-Object { $_.Thumbprint -notin $existingThumbprints })
      $certificate = $imported | Where-Object { $_.HasPrivateKey -and $_.Subject -ceq $publisher } | Select-Object -First 1
      if (!$certificate) { throw "The signing PFX Subject must match the fixed Store Publisher: $publisher. Update the signing certificate; do not change the package identity." }
      $signing = 'configured-certificate'
    } else {
      if ($env:MSIX_CERTIFICATE_PASSWORD) { throw 'MSIX signing secrets are incomplete.' }
      $certificate = New-SelfSignedCertificate -Type Custom -Subject $publisher -KeyUsage DigitalSignature -FriendlyName 'BiliSail preview package signing' -CertStoreLocation Cert:\CurrentUser\My -KeyExportPolicy NonExportable -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(1) -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
      $createdCertificates = @($certificate)
      $signing = 'self-signed-preview'
    }
    if ($certificate.NotAfter -le (Get-Date)) { throw 'The MSIX signing certificate has expired.' }
    Invoke-BuildStage 'Windows MSIX and MSI signing' {
      Invoke-BuildCommand $signTool @('sign', '/fd', 'SHA256', '/sha1', $certificate.Thumbprint, '/s', 'My', $Destination) | Out-Host
      Confirm-WindowsMsixSignature $Destination $certificate.Thumbprint
      Invoke-BuildCommand $signTool @('sign', '/fd', 'SHA256', '/sha1', $certificate.Thumbprint, '/s', 'My', $msi) | Out-Host
    }
    $unsignedBundle = Join-Path $WorkingDirectory 'unsigned-setup.exe'
    Invoke-BuildStage 'Windows Burn bundle' { New-WindowsBundle $Wix $msi $unsignedBundle $Version $Architecture -Resources $installerResources }
    Invoke-BuildStage 'Windows Burn signing' {
      Complete-WindowsBundleSigning $Wix $unsignedBundle $setup $WorkingDirectory {
        param($file)
        Invoke-BuildCommand $signTool @('sign', '/fd', 'SHA256', '/sha1', $certificate.Thumbprint, '/s', 'My', $file)
      }
    }
    Invoke-BuildStage 'Windows installer package validation' {
      & (Join-Path $PSScriptRoot 'test-windows-installer-packages.ps1') -Wix $Wix -Msi $msi -Bundle $setup -WorkingDirectory $WorkingDirectory -Architecture $Architecture | Out-Host
    }
    Export-Certificate -Cert $certificate -FilePath ([System.IO.Path]::ChangeExtension($Destination, '.cer')) | Out-Null
    return $signing
  } finally {
    if ($certificateFile -and (Test-Path -LiteralPath $certificateFile)) { Remove-Item -LiteralPath $certificateFile }
    foreach ($createdCertificate in $createdCertificates) {
      if ($createdCertificate.HasPrivateKey) { Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($createdCertificate.Thumbprint)" -DeleteKey }
      else { Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($createdCertificate.Thumbprint)" }
    }
  }
}

if ($Version -cnotmatch '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\+(0|[1-9]\d*)$') {
  throw 'Version must be x.y.z+N, for example 0.1.0+1.'
}
$buildName, $buildNumber = $Version.Split('+')
$isWindowsTarget = $Target -in @('windows-x64', 'windows-arm64')
$windowsArch = if ($isWindowsTarget) { $Target.Substring(8) } else { $null }
$isMacOSTarget = $Target -in @('macos-arm64', 'macos-x64')
$macosArch = if ($Target -eq 'macos-arm64') { 'arm64' } elseif ($Target -eq 'macos-x64') { 'x86_64' } else { $null }
$androidTarget = if ($Target.StartsWith('android-')) { Get-AndroidTarget $Target } else { $null }
$androidVersionCode = if ($androidTarget) { Get-AndroidVersionCode $Version } else { $null }
if ($isWindowsTarget -and @(($Version -split '[.+]') | Where-Object { [long]$_ -gt 65535 }).Count) {
  throw 'MSIX version components must be at most 65535.'
}
if ($isWindowsTarget) { $msiVersion = Get-WindowsMsiVersion $Version }
if ($isWindowsTarget -and (!$IsWindows -or [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant() -ne $windowsArch)) {
  throw "$Target requires a matching Windows $windowsArch host (Flutter selects the target from the host)."
}
if ($Target -eq 'macos-arm64' -and (!$IsMacOS -or [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'Arm64')) {
  throw 'macos-arm64 requires an Apple Silicon macOS host.'
}
if ($Target -eq 'macos-x64' -and !$IsMacOS) {
  throw 'macos-x64 requires macOS with the x86_64 Xcode SDK.'
}
if ($Target -eq 'ios-arm64' -and !$IsMacOS) {
  throw 'ios-arm64 requires a macOS host with Xcode.'
}
if ($Target -eq 'linux-x64' -and (!$IsLinux -or [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64')) {
  throw 'linux-x64 requires a Linux x64 host.'
}

$name = "BiliSail-$Version-$Target"
$outputRoot = Join-Path $repoRoot "artifacts/$Target"
$releaseDir = Join-Path $outputRoot 'release'
# Fail before dependency/toolchain/native work; creating diagnostics later must
# not be mistaken for a stale release directory.
if (Test-Path -LiteralPath $outputRoot) { throw "$outputRoot already exists. Move it aside before rebuilding." }

$oldMacSigningIdentity = $env:FLUTTER_XCODE_CODE_SIGN_IDENTITY
$oldMacSigningStyle = $env:FLUTTER_XCODE_CODE_SIGN_STYLE
$oldMacArchs = $env:FLUTTER_XCODE_ARCHS
$androidSigning = $null
$androidCertificateSha256 = $null
$macosValidation = $null
Push-Location $repoRoot
try {
  if ($AndroidPreviewSigning -and !$androidTarget) {
    throw 'AndroidPreviewSigning is only valid for Android packages.'
  }
  if ($androidTarget) {
    $androidSigning = Initialize-AndroidSigning -Preview:$AndroidPreviewSigning
  }
  # Finish SDK bootstrap before capturing the machine-readable version.
  Invoke-BuildStage 'Flutter SDK bootstrap' { Invoke-BuildCommand flutter @('--version') }
  $sdkJson = & flutter --version --machine
  if ($LASTEXITCODE -ne 0) { throw 'Could not read Flutter SDK version.' }
  $sdk = $sdkJson | ConvertFrom-Json
  $flutterRevision = (Get-Content -LiteralPath (Join-Path $repoRoot '.flutter-version') -Raw).Trim()
  if ($sdk.channel -cne 'stable' -or $sdk.frameworkRevision -cne $flutterRevision) {
    throw "This checkout requires Flutter stable at $flutterRevision. Found $($sdk.channel) at $($sdk.frameworkRevision)."
  }
  if ($isWindowsTarget) {
    $flutterRoot = Split-Path (Split-Path (Get-Command flutter).Source -Parent) -Parent
    $dartBinary = Join-Path $flutterRoot 'bin/cache/dart-sdk/bin/dart.exe'
    if ((Get-WindowsBinaryArchitecture $dartBinary) -cne $windowsArch) {
      throw "Flutter uses the wrong Dart ABI for $Target. Prepare the native Dart SDK before building."
    }
  }
  $revision = & git rev-parse HEAD
  if ($LASTEXITCODE -ne 0) { throw 'Could not read source revision.' }
  $sourceChanges = & git status --porcelain
  if ($LASTEXITCODE -ne 0) { throw 'Could not read source status.' }
  $sourceDirty = [bool]$sourceChanges
  $lockHash = (Get-FileHash -LiteralPath 'pubspec.lock' -Algorithm SHA256).Hash
  $script:BuildTimingFile = Join-Path $outputRoot 'diagnostics/build-timings.json'
  Invoke-BuildStage 'Strict Pub resolution' { Invoke-BuildDependencyCommand flutter @('pub', 'get', '--enforce-lockfile') }
  # Publish readiness after resolution without moving pub ahead of the source
  # provenance snapshot. A later native failure may still reuse these downloads.
  if ($env:GITHUB_ACTIONS -eq 'true' -and $env:GITHUB_OUTPUT) {
    'pub-resolved=true' >> $env:GITHUB_OUTPUT
  }
  if ($isWindowsTarget) {
    # Resolve and validate app-local CRT files before the costly mux/app builds.
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $vcComponent = if ($windowsArch -eq 'arm64') { 'Microsoft.VisualStudio.Component.VC.Tools.ARM64' } else { 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' }
    $visualStudio = & $vswhere -latest -products '*' -requires $vcComponent -property installationPath
    if ($LASTEXITCODE -ne 0 -or !$visualStudio) { throw 'Visual Studio C++ installation was not found.' }
    $runtime = Get-ChildItem "$visualStudio/VC/Redist/MSVC/*/$windowsArch/Microsoft.VC*.CRT" -Directory | Sort-Object FullName -Descending | Select-Object -First 1
    if (!$runtime) { throw "Visual C++ $windowsArch redistributable DLLs were not found." }
    $windowsRuntimeFiles = @(Get-WindowsRuntimeFiles $runtime.FullName $windowsArch)
    if ($Target -eq 'windows-x64') {
      $cmake = Join-Path $visualStudio 'Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe'
      Invoke-BuildStage 'Windows media assets' {
        & (Join-Path $PSScriptRoot 'prepare-windows-media-assets.ps1') -CMake $cmake
      }
    }
  }
  Invoke-BuildStage 'SQLite assets' { Invoke-BuildCommand python @((Join-Path $PSScriptRoot 'prepare-sqlite-assets.py'), '--target', $Target) }
  Invoke-BuildStage 'Mux component preparation' { & (Join-Path $PSScriptRoot 'build-download-mux.ps1') -Target $Target }
  # Release builds must regenerate native registrants without dev-only plugins.
  # Flutter's --no-pub also skips that regeneration.
  $versionArgs = @('--release', '--build-name', $buildName, '--build-number', $buildNumber, "--dart-define=BILISAIL_RELEASE_VERSION=$Version")
  New-Item -ItemType Directory -Path $releaseDir -Force | Out-Null

  # Corresponding FFmpeg source and our wrapper/build instructions accompany
  # the release, without increasing the application installer size.
  Invoke-BuildStage 'Mux source archive' {
    $muxSources = Join-Path $outputRoot 'mux-source'
    $nativeSources = Join-Path $muxSources 'packages/bili_mux/native'
    $muxToolSources = Join-Path $muxSources 'packages/bili_mux/tool'
    $ffmpegSources = Join-Path $muxSources 'build/download_mux'
    $buildToolSources = Join-Path $muxSources 'tool'
    New-Item -ItemType Directory -Path $nativeSources, $muxToolSources, $ffmpegSources, $buildToolSources -Force | Out-Null
    Get-ChildItem -LiteralPath 'packages/bili_mux/native' -File |
      Copy-Item -Destination $nativeSources
    Get-ChildItem -LiteralPath 'packages/bili_mux/tool' -File |
      Copy-Item -Destination $muxToolSources
    Copy-Item -LiteralPath 'packages/bili_mux/README.md', 'packages/bili_mux/LICENSE-FFmpeg.txt' -Destination (Join-Path $muxSources 'packages/bili_mux')
    Copy-Item -LiteralPath 'build/download_mux/n9.0.2.tar.gz' -Destination $ffmpegSources
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'build-download-mux.ps1') -Destination $buildToolSources
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'mux-cache.ps1'), (Join-Path $PSScriptRoot 'mux-source.ps1'),
      (Join-Path $PSScriptRoot 'android-targets.ps1'), (Join-Path $PSScriptRoot 'android-targets.json'),
      (Join-Path $PSScriptRoot 'windows-architecture.ps1'),
      (Join-Path $PSScriptRoot 'windows-mux-toolchain.ps1'), (Join-Path $PSScriptRoot 'windows-mux-toolchains.json') -Destination $buildToolSources
    Copy-Item -LiteralPath "packages/bili_mux/native/prebuilt/$Target/configure.log" -Destination $muxSources
    if ($isWindowsTarget -and (Test-Path -LiteralPath "packages/bili_mux/native/prebuilt/$Target/toolchain.txt")) {
      Copy-Item -LiteralPath "packages/bili_mux/native/prebuilt/$Target/toolchain.txt" -Destination $muxSources
    }
    Compress-Archive -Path (Join-Path $muxSources '*') -DestinationPath (Join-Path $releaseDir "$name.mux-source.zip") -CompressionLevel Optimal
  }

  switch ($Target) {
    'ios-arm64' {
      Invoke-BuildStage 'Flutter iOS build' { Invoke-BuildDependencyCommand flutter (@('build', 'ios', '--no-codesign') + $versionArgs) }
      $payload = Join-Path $outputRoot 'Payload'
      New-Item -ItemType Directory -Path $payload | Out-Null
      $app = Join-Path $payload 'Runner.app'
      Invoke-BuildCommand ditto @('build/ios/iphoneos/Runner.app', $app)
      $info = Join-Path $app 'Info.plist'
      $iosVersionName = & plutil -extract CFBundleShortVersionString raw -o - $info
      if ($LASTEXITCODE -ne 0 -or $iosVersionName -cne $buildName) { throw 'iOS bundle version name does not match.' }
      $iosBuildNumber = & plutil -extract CFBundleVersion raw -o - $info
      if ($LASTEXITCODE -ne 0 -or $iosBuildNumber -cne $buildNumber) { throw 'iOS bundle build number does not match.' }
      $iosBundleId = & plutil -extract CFBundleIdentifier raw -o - $info
      if ($LASTEXITCODE -ne 0 -or $iosBundleId -cne 'dev.bilisail.bilisail') { throw 'iOS bundle identity does not match.' }
      Invoke-BuildCommand lipo @((Join-Path $app 'Runner'), '-verify_arch', 'arm64')
      foreach ($required in @('Frameworks/App.framework/App', 'Frameworks/Flutter.framework/Flutter', 'Frameworks/BiliMux.framework/BiliMux')) {
        $binary = Join-Path $app $required
        if (!(Test-Path -LiteralPath $binary)) { throw "iOS framework is missing: $required" }
        Invoke-BuildCommand lipo @($binary, '-verify_arch', 'arm64')
      }
      $muxFramework = Join-Path $app 'Frameworks/BiliMux.framework'
      Confirm-IosMuxFrameworkLayout $muxFramework
      $muxInfo = Join-Path $muxFramework 'Info.plist'
      foreach ($key in @{ CFBundleExecutable = 'BiliMux'; CFBundleIdentifier = 'dev.bilisail.mux'; CFBundlePackageType = 'FMWK' }.GetEnumerator()) {
        $actual = & plutil -extract $key.Key raw -o - $muxInfo
        if ($LASTEXITCODE -ne 0 -or $actual -cne $key.Value) { throw "Invalid iOS BiliMux framework plist key: $($key.Key)" }
      }
      Copy-Item -LiteralPath 'THIRD_PARTY_NOTICES.md' -Destination $app
      Invoke-BuildStage 'iOS sideload preparation' { Invoke-BuildCommand python3 @((Join-Path $PSScriptRoot 'ios-sideload.py'), '--prepare-app', $app) }
      $package = Join-Path $releaseDir "$name-unsigned.ipa"
      Invoke-BuildStage 'IPA archive export' { Invoke-BuildCommand ditto @('-c', '-k', '--keepParent', $payload, $package) }
      $ipa = [System.IO.Compression.ZipFile]::OpenRead($package)
      try {
        if (!$ipa.GetEntry('Payload/Runner.app/Info.plist') -or !$ipa.GetEntry('Payload/Runner.app/Frameworks/BiliMux.framework/BiliMux')) {
          throw 'Unsigned IPA has an invalid Payload layout.'
        }
        $muxPrefix = 'Payload/Runner.app/Frameworks/BiliMux.framework/'
        Confirm-IosMuxFrameworkEntries @($ipa.Entries.FullName | Where-Object { $_.StartsWith($muxPrefix, [System.StringComparison]::Ordinal) } | ForEach-Object { $_.Substring($muxPrefix.Length) })
      } finally { $ipa.Dispose() }
      Invoke-BuildStage 'IPA validation' { Invoke-BuildCommand python3 @((Join-Path $PSScriptRoot 'ios-sideload.py'), '--verify-ipa', $package) }
      $signing = 'unsigned-requires-apple-signing'
    }
    'linux-x64' {
      Invoke-BuildCommand flutter @('config', '--enable-linux-desktop')
      Invoke-BuildStage 'Flutter Linux build' { Invoke-BuildDependencyCommand flutter (@('build', 'linux', '--target-platform', 'linux-x64') + $versionArgs) }
      Invoke-BuildStage 'Linux package and Runtime validation' { Invoke-BuildCommand bash @((Join-Path $PSScriptRoot 'package-linux.sh'), $Version, $releaseDir) }
      $package = Join-Path $releaseDir "$name.AppImage"
      foreach ($extension in @('AppImage', 'flatpak', 'deb')) {
        $file = Join-Path $releaseDir "$name.$extension"
        if (!(Test-Path -LiteralPath $file -PathType Leaf) -or (Get-Item -LiteralPath $file).Length -eq 0) {
          throw "Missing or empty Linux package: $file"
        }
      }
      $signing = 'unsigned-sha256'
    }
    { $_ -in @('android-arm64', 'android-armv7') } {
      Invoke-BuildStage 'Flutter Android build' {
        # Give Maven repositories time to recover after Flutter retries Gradle.
        $buildArgs = @('build', 'apk', '--target-platform', $androidTarget.flutterTarget, '--split-per-abi') + $versionArgs
        Invoke-BuildDependencyCommand flutter $buildArgs -RetryDelaySeconds 30
      }
      $package = Join-Path $releaseDir "$name.apk"
      Invoke-BuildStage 'APK artifact copy' { Copy-Item -LiteralPath "build/app/outputs/flutter-apk/app-$($androidTarget.abi)-release.apk" -Destination $package }
      $apk = [System.IO.Compression.ZipFile]::OpenRead($package)
      try {
        $abis = @($apk.Entries.FullName | Where-Object { $_ -match '^lib/' } | ForEach-Object { $_.Split('/')[1] } | Sort-Object -Unique)
        if ($abis.Count -ne 1 -or $abis[0] -cne $androidTarget.abi) { throw 'APK contains unexpected native ABIs.' }
      } finally { $apk.Dispose() }
      $sdkRoot = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
      Invoke-BuildCommand python @((Join-Path $PSScriptRoot 'verify-android-apk.py'), '--apk', $package, '--sdk', $sdkRoot, '--target', $Target, '--check-staging')
      $androidVersionCode = Confirm-AndroidApkVersion $package $Version
      Confirm-AndroidMediaNotificationResources $package
      Write-Output "Verified APK manifest: versionName=$buildName, versionCode=$androidVersionCode"
      $androidCertificateSha256 = Invoke-BuildStage 'APK signature validation' { Confirm-AndroidApkSigning $package $androidSigning }
      $signing = $androidSigning.Signing
    }
    { $_ -in @('windows-x64', 'windows-arm64') } {
      $installerWork = Join-Path $outputRoot 'installer-work'
      New-Item -ItemType Directory -Path $installerWork | Out-Null
      $wix = Invoke-BuildStage 'WiX tool setup' { Initialize-WindowsInstallerTools (Join-Path $installerWork 'tools') }
      # Native toolchain diagnostics can print the compiler environment. Signing
      # happens later and these credentials must not reach build hooks.
      $msixCertificate = $env:MSIX_CERTIFICATE_BASE64
      $msixPassword = $env:MSIX_CERTIFICATE_PASSWORD
      try {
        $env:MSIX_CERTIFICATE_BASE64 = $null
        $env:MSIX_CERTIFICATE_PASSWORD = $null
        Invoke-BuildStage 'Flutter Windows build' { Invoke-BuildDependencyCommand flutter (@('build', 'windows', '--verbose') + $versionArgs) }
      } finally {
        $env:MSIX_CERTIFICATE_BASE64 = $msixCertificate
        $env:MSIX_CERTIFICATE_PASSWORD = $msixPassword
      }
      $staging = Join-Path $outputRoot $name
      Copy-Item -LiteralPath "build/windows/$windowsArch/runner/Release" -Destination $staging -Recurse
      if (!(Test-Path -LiteralPath (Join-Path $staging 'bilisail.exe'))) { throw 'Windows executable is missing.' }
      # An existing local build directory can still contain the pre-rename EXE.
      $oldExecutable = Join-Path $staging 'bili_lite.exe'
      if (Test-Path -LiteralPath $oldExecutable) { Remove-Item -LiteralPath $oldExecutable }
      # Copy the preflighted runtime set; keep the final whole-payload check.
      foreach ($dll in $windowsRuntimeFiles) {
        Copy-Item -LiteralPath $dll.FullName -Destination $staging
      }
      Confirm-WindowsPayloadArchitecture $staging $windowsArch
      Copy-Item -LiteralPath 'THIRD_PARTY_NOTICES.md' -Destination $staging
      $wixLicenseDir = Join-Path $staging 'data/licenses/wix'
      New-Item -ItemType Directory -Path $wixLicenseDir -Force | Out-Null
      Copy-Item -Path 'windows/licenses/wix/*' -Destination $wixLicenseDir
      $package = Join-Path $releaseDir "$name.msix"
      $signing = Invoke-BuildStage 'Windows packaging and signing' { New-SignedWindowsPackages $staging $package $Version $wix $installerWork $windowsArch }
    }
    { $_ -in @('macos-arm64', 'macos-x64') } {
      $arm64Only = if ($Target -eq 'macos-arm64') { '--enable-macos-arm64-only' } else { '--no-enable-macos-arm64-only' }
      Invoke-BuildCommand flutter @('config', '--enable-macos-desktop', $arm64Only)
      # Flutter forwards FLUTTER_XCODE_* settings to xcodebuild.
      # Select one architecture so the mux framework and Flutter app match.
      $env:FLUTTER_XCODE_ARCHS = $macosArch
      $env:FLUTTER_XCODE_CODE_SIGN_IDENTITY = '-'
      $env:FLUTTER_XCODE_CODE_SIGN_STYLE = 'Manual'
      Invoke-BuildStage 'Flutter macOS build' { Invoke-BuildDependencyCommand flutter (@('build', 'macos') + $versionArgs) }
      $builtApp = 'build/macos/Build/Products/Release/BiliSail.app'
      foreach ($binary in @(
        'MacOS/BiliSail', 'Frameworks/App.framework/App', 'Frameworks/FlutterMacOS.framework/FlutterMacOS',
        'Frameworks/BiliMux.framework/BiliMux', 'Frameworks/Mpv.framework/Mpv',
        'Frameworks/media_kit_event_loop.framework/media_kit_event_loop',
        'Frameworks/media_kit_video.framework/media_kit_video'
      )) {
        Invoke-BuildCommand lipo @((Join-Path $builtApp "Contents/$binary"), '-verify_arch', $macosArch)
      }
      $staging = Join-Path $outputRoot $name
      New-Item -ItemType Directory -Path $staging -Force | Out-Null
      Invoke-BuildCommand ditto @('build/macos/Build/Products/Release/BiliSail.app', (Join-Path $staging 'BiliSail.app'))
      $infoPlist = Join-Path $staging 'BiliSail.app/Contents/Info.plist'
      $macosVersionName = & plutil -extract CFBundleShortVersionString raw -o - $infoPlist
      if ($LASTEXITCODE -ne 0 -or $macosVersionName -cne $buildName) { throw 'macOS bundle version name does not match.' }
      $macosBuildNumber = & plutil -extract CFBundleVersion raw -o - $infoPlist
      if ($LASTEXITCODE -ne 0 -or $macosBuildNumber -cne $buildNumber) { throw 'macOS bundle build number does not match.' }
      Write-Output "Verified macOS bundle: versionName=$macosVersionName, buildNumber=$macosBuildNumber"
      # Intel hosted GUI smoke is excluded from packaging; keep static validation.
      $macosValidation = Invoke-BuildStage 'macOS signing and smoke validation' { Test-MacOSReleaseApp (Join-Path $staging 'BiliSail.app') (Join-Path $outputRoot 'validation') -SkipRuntimeSmoke:($Target -eq 'macos-x64') }
      Copy-Item -LiteralPath 'THIRD_PARTY_NOTICES.md' -Destination $staging
      # A root-level Applications link gives Finder a drag-to-install destination.
      Invoke-BuildCommand ln @('-s', '/Applications', (Join-Path $staging 'Applications'))
      $package = Join-Path $releaseDir "$name.dmg"
      # Keep bundle permissions and symlinks in a compressed, read-only HFS+ image.
      Invoke-BuildStage 'DMG packaging and verification' {
        Invoke-BuildCommand hdiutil @('create', '-volname', 'BiliSail', '-srcfolder', $staging, '-fs', 'HFS+', '-format', 'UDZO', $package)
        Invoke-BuildCommand hdiutil @('verify', $package)
      }
      $signing = 'ad-hoc-not-notarized'
    }
  }

  if ((Get-FileHash -LiteralPath 'pubspec.lock' -Algorithm SHA256).Hash -ne $lockHash) {
    throw 'Build changed pubspec.lock; do not publish this package.'
  }
  $metadata = [ordered]@{
    version = $Version
    target = $Target
    sourceRevision = $revision
    sourceDirty = $sourceDirty
    androidVersionCode = $androidVersionCode
    androidAbi = if ($androidTarget) { $androidTarget.abi } else { $null }
    androidApkSha256 = if ($androidTarget) { (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash.ToLowerInvariant() } else { $null }
    androidSigningCertificateSha256 = $androidCertificateSha256
    flutterChannel = $sdk.channel
    flutterVersion = $sdk.frameworkVersion
    flutterRevision = $sdk.frameworkRevision
    engineRevision = $sdk.engineRevision
    dartVersion = $sdk.dartSdkVersion
    signing = $signing
    macosValidation = $macosValidation
    windowsMsiVersion = if ($isWindowsTarget) { $msiVersion } else { $null }
    windowsMsixVersion = if ($isWindowsTarget) { $Version.Replace('+', '.') } else { $null }
    windowsMsixIdentity = if ($isWindowsTarget) { $script:windowsMsixIdentity } else { $null }
    macosVersionName = if ($isMacOSTarget) { $macosVersionName } else { $null }
    macosBuildNumber = if ($isMacOSTarget) { $macosBuildNumber } else { $null }
    iosVersionName = if ($Target -eq 'ios-arm64') { $iosVersionName } else { $null }
    iosBuildNumber = if ($Target -eq 'ios-arm64') { $iosBuildNumber } else { $null }
    iosBundleIdentifier = if ($Target -eq 'ios-arm64') { $iosBundleId } else { $null }
    linuxPackaging = if ($Target -eq 'linux-x64') { Get-Content (Join-Path $outputRoot 'linux-packaging.json') -Raw | ConvertFrom-Json } else { $null }
    windowsInstallerToolVersion = if ($isWindowsTarget) { $script:WindowsWixVersion } else { $null }
    runnerImage = $env:ImageVersion
    pubspecLockSha256 = $lockHash.ToLowerInvariant()
  }
  $metadataPath = Join-Path $releaseDir "$name.build-info.json"
  $metadata | ConvertTo-Json | Set-Content -LiteralPath $metadataPath -Encoding utf8
  foreach ($file in @(Get-ChildItem -LiteralPath $releaseDir -File | ForEach-Object { $_.FullName })) {
    $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $([System.IO.Path]::GetFileName($file))" | Set-Content -LiteralPath "$file.sha256" -Encoding ascii
  }
  Write-Output "Packaged $package"
  if ($Target -eq 'linux-x64') { Write-Output "Also packaged $name.flatpak and $name.deb" }
  if ($isWindowsTarget) { Write-Output "Also packaged $name.msi and $name.exe" }
} finally {
  Save-BuildStageTimings
  Clear-AndroidSigning $androidSigning
  if ($isMacOSTarget) {
    $env:FLUTTER_XCODE_CODE_SIGN_IDENTITY = $oldMacSigningIdentity
    $env:FLUTTER_XCODE_CODE_SIGN_STYLE = $oldMacSigningStyle
    $env:FLUTTER_XCODE_ARCHS = $oldMacArchs
  }
  Pop-Location
}

# Exercise the real Android Gradle Plugin against disposable copies of the
# native builds. Never corrupt a user's prebuilt binaries to test rejection.
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
$wrapper = Join-Path $repo $(if ($IsWindows) { 'android/gradlew.bat' } else { 'android/gradlew' })
$build = [IO.Path]::GetFullPath((Join-Path $repo 'build'))
$fixture = Join-Path $build "mux-staging-$([guid]::NewGuid().ToString('N'))"
$plugin = Join-Path $fixture 'packages/bili_mux'
$gradle = Join-Path $plugin 'android'

function Invoke-MuxStaging([string]$Platform, [string]$Variant = 'Release', [string]$Reject, [switch]$Development) {
  $property = "-PbilisailDevelopmentBuild=$($Development.IsPresent.ToString().ToLowerInvariant())"
  $output = & $wrapper --offline -p $gradle $property "-Ptarget-platform=$Platform" "merge${Variant}JniLibFolders" "merge${Variant}Assets" 2>&1 | Out-String
  if ($Reject) {
    if (!$LASTEXITCODE -or !$output.Contains($Reject)) { throw "Expected '$Reject' from Gradle. $output" }
  } elseif ($LASTEXITCODE) { throw $output }
}

try {
  foreach ($file in @('tool/android-targets.json', 'packages/bili_mux/android/build.gradle',
      'packages/bili_mux/tool/build.sh', 'packages/bili_mux/LICENSE-FFmpeg.txt')) {
    $destination = Join-Path $fixture $file
    New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $repo $file) -Destination $destination
  }
  $settings = Get-Content -LiteralPath (Join-Path $repo 'android/settings.gradle.kts') -Raw
  if ($settings -notmatch 'id\("com.android.application"\) version "([0-9.]+)"') { throw 'Missing AGP version.' }
  [IO.File]::WriteAllText((Join-Path $gradle 'settings.gradle'), @"
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
plugins { id 'com.android.application' version '$($Matches[1])' apply false }
"@)
  $prebuilt = Join-Path $plugin 'native/prebuilt'
  New-Item -ItemType Directory -Path $prebuilt -Force | Out-Null
  foreach ($target in @('android-arm64', 'android-armv7', 'android-x64')) {
    Copy-Item -LiteralPath (Join-Path $repo "packages/bili_mux/native/prebuilt/$target") -Destination $prebuilt -Recurse
  }
  foreach ($platform in @('android-arm64', 'android-arm', 'android-arm64')) {
    Invoke-MuxStaging $platform
    $abi = if ($platform -eq 'android-arm') { 'armeabi-v7a' } else { 'arm64-v8a' }
    $staged = @(Get-ChildItem (Join-Path $gradle 'build/mux-assets/release') -Recurse -File)
    if ($staged.Count -ne 4 -or @($staged | Where-Object { $_.Directory.Name -cne $abi }).Count) {
      throw "Stale library or notice for $platform."
    }
  }
  Invoke-MuxStaging 'android-arm,android-arm64' 'Debug'
  $staged = @(Get-ChildItem (Join-Path $gradle 'build/mux-assets/debug') -Recurse -File)
  if ($staged.Count -ne 8) { throw 'Incomplete two-ABI staging.' }
  Invoke-MuxStaging 'android-x64' 'Debug'
  Invoke-MuxStaging 'android-x64' -Reject 'Unsupported release mux target'
  Invoke-MuxStaging 'android-x64' -Development
  if (!(Test-Path -LiteralPath (Join-Path $gradle 'build/mux-assets/release/jniLibs/x86_64/libbili_mux.so'))) {
    throw 'Missing development-only emulator mux.'
  }
  $library = Join-Path $prebuilt 'android-armv7/libbili_mux.so'
  Copy-Item -LiteralPath (Join-Path $prebuilt 'android-arm64/libbili_mux.so') -Destination $library -Force
  Invoke-MuxStaging 'android-arm' -Reject 'Wrong mux ELF'
  Remove-Item -LiteralPath $library
  Invoke-MuxStaging 'android-arm64,android-arm' -Reject 'Missing libbili_mux.so'
  Write-Output 'Android mux staging checks passed.'
} finally {
  if ([IO.Path]::GetFullPath($fixture) -cne $fixture -or (Split-Path $fixture -Parent) -cne $build -or
      (Split-Path $fixture -Leaf) -cnotmatch '^mux-staging-[a-f0-9]{32}$') { throw 'Unsafe staging test cleanup path.' }
  if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}

$ErrorActionPreference = 'Stop'
$work = [IO.Directory]::CreateTempSubdirectory('bilisail-video-sdk-').FullName
$previousExit = $global:LASTEXITCODE
try {
  $tool = Join-Path $work 'tool'
  $native = Join-Path $work 'windows/native/layered'
  New-Item -ItemType Directory -Path $tool, $native -Force | Out-Null
  $scriptPath = Join-Path $tool 'prepare-windows-layered-sdk.ps1'
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'prepare-windows-layered-sdk.ps1') -Destination $scriptPath
  $pin = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../windows/native/layered/sdk.json') -Raw | ConvertFrom-Json -AsHashtable
  if ($pin.version -cnotmatch '^v[0-9]+\.[0-9]+\.[0-9]+$' -or $pin.sha256['windows-x64'] -ceq $pin.sha256['windows-arm64']) {
    throw 'Expected a pinned version and different Windows SDKs.'
  }
  foreach ($target in 'windows-x64', 'windows-arm64') {
    if ($pin.sha256[$target] -cnotmatch '^[a-f0-9]{64}$') { throw "Missing digest for $target." }
    $pin.sha256[$target] = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($target))).ToLowerInvariant()
  }
  $pin | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $native 'sdk.json')
  function curl.exe {
    if ($args[-1] -cne $fixture.url) { throw "Unexpected download URL: $($args[-1])" }
    $fixture.downloads++
    [IO.File]::WriteAllText($args[[Array]::IndexOf($args, '--output') + 1], $fixture.payload)
    $global:LASTEXITCODE = $fixture.exitCode
  }
  foreach ($target in 'windows-x64', 'windows-arm64') {
    $fixture = @{
      url = "https://github.com/CKopoer/bilisail-mpv-windows/releases/download/$($pin.version)/mpv-dev-$target.zip"
      downloads = 0
      payload = $target
      exitCode = 0
    }
    $sdk = & $scriptPath -Target $target
    $hit = & $scriptPath -Target $target
    if ($fixture.downloads -ne 1 -or $sdk.Path -cne $hit.Path -or $sdk.Sha256 -cne $pin.sha256[$target] -or
        [IO.File]::ReadAllText($sdk.Path) -cne $target) { throw "Incorrect SDK reuse for $target." }
    [IO.File]::WriteAllText($sdk.Path, 'corrupt')
    $fixture.payload = 'wrong architecture'
    $failure = $null
    try { & $scriptPath -Target $target } catch { $failure = $_.Exception.Message }
    if ($failure -notlike '*SHA-256 mismatch*' -or [IO.File]::ReadAllText($sdk.Path) -cne 'corrupt' -or
        (Get-ChildItem -LiteralPath $work -Recurse -Filter '*.tmp')) { throw "Invalid SDK was not rejected for $target." }
    $fixture.payload = $target
    $fixture.exitCode = 22
    $failure = $null
    try { & $scriptPath -Target $target } catch { $failure = $_.Exception.Message }
    if ($failure -notlike '*Could not download*' -or (Get-ChildItem -LiteralPath $work -Recurse -Filter '*.tmp')) {
      throw 'A failed download must not publish an SDK.'
    }
    $fixture.exitCode = 0
    $repaired = & $scriptPath -Target $target
    if ($fixture.downloads -ne 4 -or [IO.File]::ReadAllText($repaired.Path) -cne $target) { throw 'SDK repair failed.' }
  }
  Write-Output 'Windows video SDK download and integrity checks passed.'
} finally {
  $global:LASTEXITCODE = $previousExit
  if ([IO.Path]::GetDirectoryName($work) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -or
      [IO.Path]::GetFileName($work) -notlike 'bilisail-video-sdk-*') { throw 'Unsafe video SDK test cleanup path.' }
  Remove-Item -LiteralPath $work -Force -Recurse
}

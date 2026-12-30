param([Parameter(Mandatory)][ValidateSet('windows-x64', 'windows-arm64')][string]$Target)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$pin = Get-Content -LiteralPath (Join-Path $root 'windows/native/layered/sdk.json') -Raw | ConvertFrom-Json -AsHashtable
$version = $pin.version
$digest = $pin.sha256[$Target]
if ($version -cnotmatch '^v[0-9]+\.[0-9]+\.[0-9]+$' -or $digest -cnotmatch '^[a-f0-9]{64}$') {
  throw "Invalid Windows video SDK pin for $Target."
}

$name = "mpv-dev-$Target.zip"
$url = "https://github.com/CKopoer/bilisail-mpv-windows/releases/download/$version/$name"
$directory = Join-Path $root "build/layered-sdk/$version"
$archive = Join-Path $directory $name
if (!(Test-Path -LiteralPath $archive -PathType Leaf) -or (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $digest) {
  New-Item -ItemType Directory -Path $directory -Force | Out-Null
  $temporary = Join-Path $directory "$name-$([guid]::NewGuid().ToString('N')).tmp"
  try {
    & curl.exe --fail --location --silent --show-error --proto '=https' --retry 2 --connect-timeout 20 --max-time 180 --output $temporary $url
    if ($LASTEXITCODE -ne 0) { throw "Could not download $name from $version." }
    if ((Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash -ne $digest) {
      throw "Windows video SDK SHA-256 mismatch for $name."
    }
    Move-Item -LiteralPath $temporary -Destination $archive -Force
  } finally {
    if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary }
  }
}
Write-Host "Verified $name $version (SHA-256 $digest)"
[pscustomobject]@{ Path = $archive; Sha256 = $digest }

function Get-AndroidTarget([string]$Target) {
  $targets = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'android-targets.json') -Raw | ConvertFrom-Json
  if ($Target -cnotin $targets.PSObject.Properties.Name) {
    throw "Unsupported Android target: $Target"
  }
  return $targets.$Target
}

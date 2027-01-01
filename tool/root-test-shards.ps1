function Assert-RootTestCoverage([string[]]$Expected, [object[]]$Shards) {
  $remaining = [Collections.Generic.HashSet[string]]::new($Expected, [StringComparer]::Ordinal)
  foreach ($shard in $Shards) {
    if (!$shard.Files.Count) { throw 'Empty root test shard would run the full suite.' }
    foreach ($path in $shard.Files) {
      if (!$remaining.Remove($path)) { throw "Duplicate or unexpected root test: $path" }
    }
  }
  if ($remaining.Count) { throw "Missing root tests: $($remaining -join ', ')" }
}

function Get-RootTestShards([string]$Root, [ValidateRange(1, 64)][int]$TotalShards) {
  # Every runner sees the same checkout. Break ties by path and then shard index.
  $files = @(Get-ChildItem -LiteralPath (Join-Path $Root 'test') -Recurse -Force -File -Filter '*_test.dart' -ErrorAction Stop |
    Select-Object Length, @{ Name = 'Path'; Expression = { [IO.Path]::GetRelativePath($Root, $_.FullName).Replace('\', '/') } } |
    Sort-Object -CaseSensitive @{ Expression = 'Length'; Descending = $true }, Path)
  if ($files.Count -lt $TotalShards) { throw "Cannot split $($files.Count) root tests into $TotalShards shards." }
  $shards = @(for ($i = 0; $i -lt $TotalShards; $i++) {
    @{ Bytes = 0L; Files = [Collections.Generic.List[string]]::new() }
  })
  foreach ($file in $files) {
    $target = $shards[0]
    foreach ($shard in $shards) {
      if ($shard.Bytes -lt $target.Bytes) { $target = $shard }
    }
    $target.Files.Add($file.Path)
    $target.Bytes += $file.Length
  }
  Assert-RootTestCoverage -Expected $files.Path -Shards $shards
  return $shards
}

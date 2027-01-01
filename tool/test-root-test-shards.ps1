$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'root-test-shards.ps1')

function Assert-ShardRejected([scriptblock]$Action, [string]$Reason) {
  try { & $Action } catch {
    if ($_.Exception.Message.StartsWith($Reason)) { return }
    throw
  }
  throw "Expected shard validation failure: $Reason"
}

$root = [IO.Directory]::CreateTempSubdirectory('bilisail root tests ').FullName
try {
  [IO.Directory]::CreateDirectory((Join-Path $root 'test/sub dir')) | Out-Null
  $sizes = [ordered]@{
    'test/sub dir/b_test.dart' = 5
    'test/small_test.dart' = 1
    'test/big_test.dart' = 9
    'test/sub dir/a_test.dart' = 5
    'test/help.dart' = 100
    'outside_test.dart' = 100
  }
  foreach ($entry in $sizes.GetEnumerator()) {
    [IO.File]::WriteAllText((Join-Path $root $entry.Key), 'x' * $entry.Value)
  }
  $plan = @(Get-RootTestShards $root 2)
  if ($plan.Count -ne 2 -or $plan[0].Bytes -ne 10 -or $plan[1].Bytes -ne 10 -or
      ($plan[0].Files -join ',') -cne 'test/big_test.dart,test/small_test.dart' -or
      ($plan[1].Files -join ',') -cne 'test/sub dir/a_test.dart,test/sub dir/b_test.dart') {
    throw 'Unexpected size-weighted root test distribution.'
  }
  Assert-ShardRejected { Get-RootTestShards $root 5 } 'Cannot split'
  $expected = @('a', 'b')
  Assert-ShardRejected { Assert-RootTestCoverage $expected @(@{ Files = @('a', 'a') }) } 'Duplicate'
  Assert-ShardRejected { Assert-RootTestCoverage $expected @(@{ Files = @('a') }) } 'Missing'
  Assert-ShardRejected { Assert-RootTestCoverage $expected @(@{ Files = @() }) } 'Empty'
  Write-Output 'Root test shard distribution and coverage checks passed.'
} finally {
  Remove-Item -LiteralPath $root -Recurse -Force
}

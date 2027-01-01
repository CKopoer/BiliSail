# Prepare the installer in a separate process while Flutter builds the app.
# Only the parent may write the shared diagnostics file or sign packages.
function Invoke-WindowsApplicationBuild(
  [string]$WorkingDirectory,
  [ValidateSet('x64', 'arm64')][string]$Architecture,
  [scriptblock]$BuildApplication
) {
  $certificate = $env:MSIX_CERTIFICATE_BASE64
  $password = $env:MSIX_CERTIFICATE_PASSWORD
  $parallelLevel = $env:CMAKE_BUILD_PARALLEL_LEVEL
  $job = $null
  try {
    # Both native toolchains may log their environment.
    $env:MSIX_CERTIFICATE_BASE64 = $null
    $env:MSIX_CERTIFICATE_PASSWORD = $null
    $job = Start-Job -ArgumentList $PSScriptRoot, $WorkingDirectory, $Architecture -ScriptBlock {
      param($Tools, $Work, $Arch)
      $ErrorActionPreference = 'Stop'
      . (Join-Path $Tools 'build-stage.ps1')
      . (Join-Path $Tools 'windows-installers.ps1')
      $wix = Invoke-BuildStage 'WiX tool setup' { Initialize-WindowsInstallerTools (Join-Path $Work 'tools') }
      $resources = Invoke-BuildStage 'Windows installer helper and artwork' { Initialize-WindowsInstallerResources $Work $Arch }
      @{ Wix = $wix; Resources = $resources; Timings = $script:BuildStageTimings.ToArray() }
    }

    # MSBuild project concurrency complements the per-target /MP limit.
    if ($env:GITHUB_ACTIONS -eq 'true' -and !$parallelLevel) { $env:CMAKE_BUILD_PARALLEL_LEVEL = '2' }
    Invoke-BuildStage 'Flutter Windows build' $BuildApplication | Out-Host
    $installer = Receive-Job -Job $job -Wait -ErrorAction Stop
    if ($job.State -ne 'Completed' -or !$installer.Wix -or $installer.Resources.Architecture -cne $Architecture) {
      throw 'Windows installer preparation did not produce the requested tools and resources.'
    }
    foreach ($timing in $installer.Timings) { $script:BuildStageTimings.Add($timing) }
    return $installer
  } finally {
    $env:CMAKE_BUILD_PARALLEL_LEVEL = $parallelLevel
    $env:MSIX_CERTIFICATE_BASE64 = $certificate
    $env:MSIX_CERTIFICATE_PASSWORD = $password
    if ($job) { Remove-Job -Job $job -Force }
  }
}

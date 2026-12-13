$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$output = Join-Path $root 'build/hdr-display-test'
New-Item -ItemType Directory -Force -Path $output | Out-Null
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Visual Studio C++ tools are required.' }
$environment = Join-Path $vs 'VC/Auxiliary/Build/vcvars64.bat'
$compile = Join-Path $output 'compile-test.cmd'
@"
@echo off
call "$environment" >nul
if errorlevel 1 exit /b 1
cl /nologo /std:c++17 /utf-8 /EHsc /W4 /WX /MD /DNOMINMAX /DUNICODE /D_UNICODE /D_HAS_EXCEPTIONS=0 "$root/windows/tests/hdr_display_test.cpp" "$root/windows/runner/hdr_display.cpp" /Fo"$output/" /Fe"$output/hdr_display_test.exe" /link user32.lib
"@ | Set-Content -LiteralPath $compile -Encoding utf8
& cmd /d /c $compile
if ($LASTEXITCODE -ne 0) { throw 'HDR display test compilation failed.' }
& (Join-Path $output 'hdr_display_test.exe')
if ($LASTEXITCODE -ne 0) { throw 'HDR display session tests failed.' }

# Setup-PerfectPort.ps1 - builds oofer2222/MiniVI-5060 branch perfect-port (MiniXS v2 + leak fix + even pacing)
# Tuned for: RTX 5060 8 GB, 32 GB RAM, 1440p 165 Hz. Safe to re-run.
$ErrorActionPreference = 'Stop'
# Run with: irm https://raw.githubusercontent.com/oofer2222/MiniVI-5060/perfect-port/scripts/Setup-PerfectPort.ps1 | iex
# Fresh clone in C:\MiniXS (outside the user profile, so Controlled Folder Access does not block git/cargo)
$log  = Join-Path $HOME 'MiniXS-setup.log'
Start-Transcript -Path $log -Force | Out-Null
function Step($t) { Write-Host "`n=== $t ===" -ForegroundColor Cyan }
function RefreshPath { $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User') + ";$HOME\.cargo\bin" }

try {
  Step 'Checking tools (installs only what is missing)'
  RefreshPath
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    winget install --id Git.Git -e --accept-package-agreements --accept-source-agreements; RefreshPath
  } else { Write-Host 'git: OK' }
  if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    winget install --id Rustlang.Rustup -e --accept-package-agreements --accept-source-agreements; RefreshPath
  } else { Write-Host 'rust: OK' }
  $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
  $vs = if (Test-Path $vswhere) { & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath }
  if (-not $vs) {
    Write-Host 'Installing VS 2022 Build Tools (C++ + Windows SDK). Click Yes on the admin prompt.'
    winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-package-agreements --accept-source-agreements --override "--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
  } else { Write-Host "msvc: OK ($vs)" }
  if (-not $env:DXC) {
    $dxc = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\dxc.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if ($dxc) { $env:DXC = $dxc.FullName; Write-Host "dxc: $($dxc.FullName)" } else { throw 'dxc.exe not found (Windows SDK missing?)' }
  } else { Write-Host "dxc: $env:DXC" }

  Step 'Getting the perfect-port branch'
  $wt = 'C:\MiniXS'
  if (-not (Test-Path (Join-Path $wt '.git'))) {
    git clone --branch perfect-port https://github.com/oofer2222/MiniVI-5060.git $wt
  } else {
    git -C $wt fetch origin perfect-port
    git -C $wt checkout -B perfect-port origin/perfect-port
  }
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $wt 'Cargo.toml'))) { throw "git could not get the branch into $wt" }
  git -C $wt log --oneline -4

  Step 'Building MiniXS.exe (first build ~10-20 min)'
  Push-Location $wt
  cargo build --release --locked --bin MiniXS
  if ($LASTEXITCODE -ne 0) { throw "cargo build failed ($LASTEXITCODE)" }
  Pop-Location
  $bin = Join-Path $wt 'target\release'
  $exe = Join-Path $bin 'MiniXS.exe'

  Step 'Agility SDK + DLSS files'
  & $exe get-d3d12
  & $exe get-dlss

  Step 'NVIDIA shader heap profile (8 GB card -> 1024 MB). Click Yes on the admin prompt.'
  $p = Start-Process -FilePath $exe -ArgumentList 'nv-profile','--mb','1024','--exe','MiniXS.exe' -Verb RunAs -Wait -PassThru
  Write-Host "nv-profile exit code: $($p.ExitCode)"

  Step 'Display check'
  Add-Type -AssemblyName System.Windows.Forms
  $s = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $hz = (Get-CimInstance Win32_VideoController | Where-Object CurrentRefreshRate | Select-Object -First 1).CurrentRefreshRate
  Write-Host "Primary display: $($s.Width)x$($s.Height) @ $hz Hz (Windows scaling may make this read lower than native)"
  $nativeH = (Get-CimInstance Win32_VideoController | Where-Object CurrentVerticalResolution | Select-Object -First 1).CurrentVerticalResolution
  Write-Host "Native mode reported by driver: $nativeH p"
  $res = if ($nativeH -ge 1440) { '1440' } else { '1080' }

  Step 'Writing launchers'
  $common = '--series-s --res ' + $res + ' --dlss quality --set LARP_EVEN_PACING=1'
  @"
@echo off
rem MiniXS perfect-port: DLSS Quality + DLSS frame gen 2x, 60 fps base (~120 shown on 165 Hz), even pacing.
setlocal
if not defined LARP_GAME_DIR if not defined VICTORY_GAME_DIR if not defined VICTORY_GAME_EXE (echo Set VICTORY_GAME_DIR to your game folder first. & pause & exit /b 2)
if not defined LARP_GAME_DIR set "LARP_GAME_DIR=%VICTORY_GAME_EXE%"
if not defined LARP_GAME_DIR set "LARP_GAME_DIR=%VICTORY_GAME_DIR%"
"%~dp0target\release\MiniXS.exe" play $common --framegen 2x --fg-type dlss --fps 60
pause
"@ | Set-Content -Encoding ASCII (Join-Path $wt 'Play-FrameGen.cmd')
  @"
@echo off
rem MiniXS perfect-port: DLSS Quality, no frame gen, 60 fps cap (lowest latency / most stable on 8 GB).
setlocal
if not defined LARP_GAME_DIR if not defined VICTORY_GAME_DIR if not defined VICTORY_GAME_EXE (echo Set VICTORY_GAME_DIR to your game folder first. & pause & exit /b 2)
if not defined LARP_GAME_DIR set "LARP_GAME_DIR=%VICTORY_GAME_EXE%"
if not defined LARP_GAME_DIR set "LARP_GAME_DIR=%VICTORY_GAME_DIR%"
"%~dp0target\release\MiniXS.exe" play $common --fps 60
pause
"@ | Set-Content -Encoding ASCII (Join-Path $wt 'Play-NoFrameGen.cmd')

  Step 'DONE'
  Write-Host "Built: $exe"
  Write-Host "Launchers: $wt\Play-FrameGen.cmd  and  $wt\Play-NoFrameGen.cmd"
  Write-Host 'SETUP-RESULT: OK'
} catch {
  Write-Host "SETUP-RESULT: FAILED - $($_.Exception.Message)" -ForegroundColor Red
} finally {
  Stop-Transcript | Out-Null
}

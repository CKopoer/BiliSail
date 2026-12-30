param(
  [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$Label,
  [ValidateSet('compatible','layeredGpu','layered')][string[]]$Modes = @('compatible','layeredGpu','layered'),
  [ValidateRange(10, 20)][int]$Seconds = 10,
  [string]$ExePath = 'build/windows/x64/runner/Profile/bilisail.exe',
  [switch]$P010,
  [switch]$Uhd
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$dir = Join-Path $root 'build/validation'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$fixture = Join-Path $dir "windows-layered-$Label.mp4"
$color = 'colorprim=bt709:transfer=bt709:colormatrix=bt709'
$encoder = if ($P010) {
  @('-c:v','libx265','-pix_fmt','yuv420p10le','-x265-params',"${color}:log-level=error")
} else {
  @('-c:v','libx264','-pix_fmt','yuv420p','-x264-params',$color)
}
$size = if ($Uhd) { '3840x2160' } else { '1920x1080' }
& ffmpeg -hide_banner -loglevel error -nostdin -n -f lavfi -i "testsrc2=size=${size}:rate=60:duration=30" -f lavfi -i 'anullsrc=r=48000:cl=stereo:d=30' `
  -vf 'drawbox=x=iw*0.375:y=ih*0.4:w=iw*0.25:h=ih*0.2:color=white:t=fill,drawbox=x=iw*0.1:y=ih*0.4:w=iw*0.1:h=ih*0.2:color=gray:t=fill,drawbox=x=iw-32:y=0:w=32:h=ih:color=white:t=fill,drawbox=x=0:y=ih-32:w=iw:h=32:color=white:t=fill' `
  @encoder -preset ultrafast -crf 21 -colorspace bt709 -color_primaries bt709 -color_trc bt709 -g 60 -c:a aac $fixture
if ($LASTEXITCODE -ne 0) { throw 'Local chart generation failed. Choose a fresh label.' }
$description = & ffprobe -v error -select_streams v:0 -read_intervals '%+#1' -of json `
  -show_entries 'stream=color_space,color_primaries,color_transfer,color_range:frame=color_space,color_primaries,color_transfer,color_range' $fixture | ConvertFrom-Json
foreach ($track in @($description.frames[0], $description.streams[0])) {
  if ($track.color_space -ne 'bt709' -or $track.color_primaries -ne 'bt709' -or
      $track.color_transfer -ne 'bt709' -or $track.color_range -ne 'tv') {
    throw 'Expected limited-range BT.709 in the file and first frame.'
  }
}

# Read only the six known chart points while they belong to the probe.
# Reading Flutter's own window bitmap would omit the DWM video underlay.
if (!('BiliSail.LayerChart' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace BiliSail {
  public static class LayerChart {
    public static string Unavailable { get; private set; }
    struct Point { public int x, y; }
    struct Rect { public int l,t,r,b; }
    delegate bool Visitor(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visitor visitor, IntPtr data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int index);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint owner);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h, ref Point p);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern uint GetPixel(IntPtr dc, int x, int y);
    public static uint[] Check(uint pid, double dpr, bool fullscreen) {
      Unavailable = "Player window not visible";
      IntPtr h = IntPtr.Zero;
      uint owner;
      Rect bounds;
      EnumWindows((window,data) => {
        if (!IsWindowVisible(window) || GetWindowThreadProcessId(window, out owner) == 0 ||
            owner != pid || (GetWindowLong(window, -20) & 0x80) != 0) return true;
        h = window;
        return false;
      }, IntPtr.Zero);
      if (h == IntPtr.Zero || !GetClientRect(h, out bounds)) return null;
      Point center = new Point {x = bounds.r / 2, y = bounds.b / 2};
      if (!ClientToScreen(h, ref center)) return null;
      // The runner restores its saved geometry before the first frame.
      // A narrow window constrains the nominal 960x540 Flutter viewport.
      double width = Math.Min(bounds.r, bounds.b * (16.0 / 9)) / dpr;
      if (!fullscreen) width = Math.Min(width, 960);
      double inset = Math.Min(3, width / 200);
      double[] dx = {-Math.Min(85, width * .113), -20, 20, width/2 - inset, 0, -width * .35};
      double[] dy = {0, 0, 0, 0, width * 9/32 - inset, 0};
      uint[] pixels = new uint[dx.Length];
      IntPtr dc = GetDC(IntPtr.Zero);
      try {
        for (int i = 0; i < pixels.Length; ++i) {
          Point p = new Point { x = center.x + (int)Math.Round(dx[i]*dpr),
                                y = center.y + (int)Math.Round(dy[i]*dpr) };
          if (GetWindowThreadProcessId(WindowFromPoint(p), out owner) == 0 ||
              owner != pid) {
            Unavailable = $"Chart point {i} is obscured at {p.x},{p.y} (center {center.x},{center.y}, client {bounds.r}x{bounds.b})";
            return null;
          }
          pixels[i] = GetPixel(dc,p.x,p.y);
        }
        return pixels;
      } finally { ReleaseDC(IntPtr.Zero, dc); }
    }
  }
}
'@
}
foreach ($mode in $Modes) {
  $name = "$Label-$mode"
  $result = Join-Path $dir "windows-gpu-playback-$name.jsonl"
  if (Test-Path -LiteralPath $result) { throw 'Use a fresh sample label.' }
  $job = Start-Job -ScriptBlock {
    param($run, $mode, $name, $exe, $file, $duration, $large)
    $env:BILI_LAYER_MODE = $mode
    $env:BILI_LAYER_CHECK_CHART = '1'
    $env:BILI_LAYER_FULLSCREEN = if ($large) { '1' } else { '0' }
    & $run -Label $name -ExePath $exe -MediaPath $file -Seconds $duration
  } -ArgumentList (Join-Path $PSScriptRoot 'test-windows-gpu-playback.ps1'),$mode,$name,([IO.Path]::GetFullPath($ExePath)),$fixture,$Seconds,$Uhd.IsPresent
  $checked = @{}
  try {
    while ($job.State -eq 'Running') {
      Start-Sleep -Milliseconds 100
      if (!(Test-Path -LiteralPath $result)) { continue }
      $line = Get-Content -LiteralPath $result -Tail 1
      if (!$line -or !$line.EndsWith('}')) { continue }
      $row = $line | ConvertFrom-Json
      if ($row.stage -notin 'first','video-warmup','detached','inline' -or $checked[$row.stage].passed) { continue }
      $pixels = [BiliSail.LayerChart]::Check($row.pid, $row.dpr, ($Uhd -and $row.stage -eq 'video-warmup'))
      if (!$pixels) {
        if (!$checked.ContainsKey($row.stage) -or [BiliSail.LayerChart]::Unavailable -ne 'Player window not visible') {
          $checked[$row.stage] = @{ passed = $false; reason = [BiliSail.LayerChart]::Unavailable }
        }
        continue
      }
      $expected = @(0xffffff,0x7f7f7f,0xff0000,0xffffff,0xffffff,0x808080)
      $ok = $true
      for ($i = 0; $i -lt $expected.Count; $i++) {
        foreach ($shift in @(0,8,16)) {
          if ([Math]::Abs((($pixels[$i] -shr $shift) -band 255) - (($expected[$i] -shr $shift) -band 255)) -gt 12) { $ok = $false }
        }
      }
      $checked[$row.stage] = @{ colors = @($pixels | ForEach-Object { '{0:x6}' -f $_ }); passed = $ok }
      if ($ok -and $row.stage -ne 'video-warmup') {
        New-Item -ItemType File -Path "$result.$($row.stage).chart-ok" | Out-Null
      }
    }
    $checked | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $dir "windows-layered-$name.colors.json")
    Receive-Job $job -ErrorAction Stop
    if ($job.State -ne 'Completed' -or $checked.Count -ne 4 -or $checked.Values.passed -contains $false) {
      throw "Incomplete or mismatched chart in $name. Keep the test window visible and unobscured."
    }
  } finally {
    if ($job.State -eq 'Running') { Stop-Job $job }
    Remove-Job $job -Force
  }
}

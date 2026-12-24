# Runs the packaged LOVE Native L1 game on Windows and verifies it.
#
# The distribution is copied to a fresh directory outside the build tree and
# run with a fresh APPDATA, so nothing of the build environment leaks in.  The
# test proves a window appears, the game renders (the screenshot it writes),
# input reaches it (posted keys change the game state) and it exits cleanly.
#
# usage:
#   pwsh -File run_love_native_windows.ps1 -DistDir .work/build/dist [-DriverDir .work/build/driver]

param(
  [Parameter(Mandatory = $true)][string]$DistDir,
  [string]$DriverDir = "",
  [int]$WindowTimeoutSeconds = 180
)

$ErrorActionPreference = "Stop"

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class LoveNativeWin32
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern uint MapVirtualKey(uint uCode, uint uMapType);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern IntPtr SetFocus(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, IntPtr lpdwProcessId);

    [DllImport("kernel32.dll")]
    public static extern uint GetCurrentThreadId();

    [DllImport("user32.dll")]
    public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, System.Text.StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    public static extern IntPtr GetDlgItem(IntPtr hDlg, int nIDDlgItem);

    public const uint WM_KEYDOWN = 0x0100;
    public const uint WM_KEYUP = 0x0101;
}
'@

function Send-Key([IntPtr]$Hwnd, [int]$Vk) {
  $scan = [int][LoveNativeWin32]::MapVirtualKey([uint32]$Vk, 0)
  # Arrows (and other extended keys) carry bit 24: without it the scan code
  # is read as another key and the game receives an unknown key name.
  $ext = 0
  if ($Vk -ge 0x21 -and $Vk -le 0x2E) { $ext = 1 -shl 24 }
  $down = [IntPtr]([int64](1 -bor ($scan -shl 16) -bor $ext))
  $up = [IntPtr]([int64](1 -bor ($scan -shl 16) -bor $ext -bor (1 -shl 30) -bor (1 -shl 31)))
  [void][LoveNativeWin32]::PostMessage($Hwnd, [LoveNativeWin32]::WM_KEYDOWN, [IntPtr]$Vk, $down)
  Start-Sleep -Milliseconds 150
  [void][LoveNativeWin32]::PostMessage($Hwnd, [LoveNativeWin32]::WM_KEYUP, [IntPtr]$Vk, $up)
  Start-Sleep -Milliseconds 150
}

$dist = (Resolve-Path $DistDir).Path
if (-not (Test-Path (Join-Path $dist "love.exe"))) { throw "no love.exe in $dist" }

$run = Join-Path $env:RUNNER_TEMP ("love-native-run-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $run | Out-Null
Copy-Item -Path (Join-Path $dist "*") -Destination $run -Recurse
if ($DriverDir -and (Test-Path $DriverDir)) {
  # The CI machine's software OpenGL driver - the package itself ships none.
  Copy-Item -Path (Join-Path $DriverDir "*") -Destination $run -Recurse -Force
}
$appdata = Join-Path $run "appdata"
New-Item -ItemType Directory -Path $appdata | Out-Null

$oldAppData = $env:APPDATA
$oldAudioDriver = $env:ALSOFT_DRIVERS
$oldGallium = $env:GALLIUM_DRIVER
$oldLpThreads = $env:LP_NUM_THREADS
$oldAutoFrames = $env:LOVE_NATIVE_AUTO_FRAMES
$env:APPDATA = $appdata
$env:ALSOFT_DRIVERS = "null"
# Safety net: the game always ends (and writes its log) even if no key is
# ever delivered; the checks below still require the posted keys to arrive.
$env:LOVE_NATIVE_AUTO_FRAMES = "100000"
# The CI machine has no GPU: use the Mesa software rasterizer if the job
# provided it (the package itself ships no driver).
$env:GALLIUM_DRIVER = "llvmpipe"
$env:LP_NUM_THREADS = "0"

$process = $null
try {
  $process = Start-Process -FilePath (Join-Path $run "love.exe") `
    -ArgumentList @((Join-Path $run "game")) -WorkingDirectory $run -PassThru

  # The window by title (set in love.load) or by process: the title is not a
  # contract and a slow boot must not lose the run.
  function Get-GameWindow {
    $h = [LoveNativeWin32]::FindWindow($null, "LOVE Native - L1")
    if ($h -ne [IntPtr]::Zero) { return $h }
    $proc = Get-Process -Id $process.Id -ErrorAction SilentlyContinue
    if ($proc) { return $proc.MainWindowHandle }
    return [IntPtr]::Zero
  }

  $deadline = (Get-Date).AddSeconds($WindowTimeoutSeconds)
  $hwnd = [IntPtr]::Zero
  while ((Get-Date) -lt $deadline) {
    if ($process.HasExited) { break }
    $hwnd = Get-GameWindow
    if ($hwnd -ne [IntPtr]::Zero) { break }
    Start-Sleep -Milliseconds 500
  }
  if ($hwnd -eq [IntPtr]::Zero) {
    Get-Process | Where-Object { $_.MainWindowTitle } |
      ForEach-Object { Write-Host "window of $($_.ProcessName): $($_.MainWindowTitle)" }
    throw "the game window never appeared (after $WindowTimeoutSeconds s)"
  }

  # love.load sets the title and then the mode: let it settle and re-find the
  # window so a recreated window is not a stale handle.
  Start-Sleep -Seconds 3
  $hwnd = Get-GameWindow
  if ($hwnd -eq [IntPtr]::Zero) { throw "the game window disappeared" }
  $title = New-Object System.Text.StringBuilder 256
  [void][LoveNativeWin32]::GetWindowText($hwnd, $title, 256)
  Write-Host "window: $hwnd title: '$title'"
  if ($title.ToString() -eq "Error") {
    # SDL's message box: the text is the static control, and it is the only
    # explanation a GUI build gives on a headless machine.
    $static = [LoveNativeWin32]::GetDlgItem($hwnd, 0xFFFF)
    $message = New-Object System.Text.StringBuilder 1024
    if ($static -ne [IntPtr]::Zero) {
      [void][LoveNativeWin32]::GetWindowText($static, $message, 1024)
    }
    throw "the engine showed an error box: $message"
  }

  # SDL drops key events while no window has keyboard focus, and a service
  # session has no foreground window.  SetFocus only works for windows of
  # the calling thread's message queue, so attach to the game's queue for
  # the duration of the focus change (the documented cross-thread way).
  [void][LoveNativeWin32]::ShowWindow($hwnd, 5)
  $gameThread = [LoveNativeWin32]::GetWindowThreadProcessId($hwnd, [IntPtr]::Zero)
  $thisThread = [LoveNativeWin32]::GetCurrentThreadId()
  [void][LoveNativeWin32]::AttachThreadInput($thisThread, $gameThread, $true)
  $foreground = [LoveNativeWin32]::SetForegroundWindow($hwnd)
  [void][LoveNativeWin32]::SetFocus($hwnd)
  [void][LoveNativeWin32]::AttachThreadInput($thisThread, $gameThread, $false)
  # Belt and braces: the activation messages SDL reacts to.
  [void][LoveNativeWin32]::PostMessage($hwnd, 0x0006, [IntPtr]1, [IntPtr]0) # WM_ACTIVATE, WA_ACTIVE
  [void][LoveNativeWin32]::PostMessage($hwnd, 0x0007, [IntPtr]0, [IntPtr]0) # WM_SETFOCUS
  Write-Host "foreground: $foreground (game thread $gameThread, this $thisThread)"
  Start-Sleep -Seconds 1

  foreach ($vk in @(0x27, 0x27, 0x27, 0x50)) { Send-Key $hwnd $vk }

  # Escape can be lost like any other key: repeat it while the process lives.
  $deadline = (Get-Date).AddSeconds(120)
  while (-not $process.HasExited -and (Get-Date) -lt $deadline) {
    Send-Key $hwnd 0x1B
    [void]$process.WaitForExit(3000)
  }
  if (-not $process.HasExited) {
    $early = Get-ChildItem -Path $appdata -Recurse -Filter run.log -ErrorAction SilentlyContinue |
      Select-Object -First 1
    if ($early) { Write-Host "run.log at timeout: $(Get-Content -Raw $early.FullName)" }
    Get-Process -Id $process.Id -ErrorAction SilentlyContinue |
      ForEach-Object {
        Write-Host "window title: '$($_.MainWindowTitle)' cpu: $($_.TotalProcessorTime) threads: $($_.Threads.Count)"
      }
    throw "the game did not exit after Escape"
  }
  if ($process.ExitCode -ne 0) { throw "the game exited with $($process.ExitCode)" }
} finally {
  if ($process -and -not $process.HasExited) { $process.Kill() }
  $env:APPDATA = $oldAppData
  $env:ALSOFT_DRIVERS = $oldAudioDriver
  $env:GALLIUM_DRIVER = $oldGallium
  $env:LP_NUM_THREADS = $oldLpThreads
  $env:LOVE_NATIVE_AUTO_FRAMES = $oldAutoFrames
}

$log = Get-ChildItem -Path $appdata -Recurse -Filter run.log -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $log) { throw "no run.log under $appdata" }
$text = Get-Content -Raw $log.FullName
Write-Host "run.log: $text"

function Field([string]$name) {
  if ($text -match ("(?:^|\s)" + [regex]::Escape($name) + "=(\S+)")) { return $Matches[1] }
  return ""
}

$fails = @()
$reason = Field "reason"
$moves = Field "moves"
$keys = Field "keys"
if ($reason -ne "escape" -and $reason -ne "frames") {
  $fails += "reason=$reason (input did not reach the game?)"
}
if (-not ($moves -match '^\d+$') -or [int]$moves -lt 3) {
  $fails += "moves=$moves (the Right keys did not move the paddle)"
}
if ((Field "poison") -ne "rejected") { $fails += "poison=$(Field 'poison') (the strict-AOT loader probe)" }
if (-not ($keys -match '^\d+$') -or [int]$keys -lt 4) { $fails += "keys=$keys" }

$shot = Get-ChildItem -Path $appdata -Recurse -Filter frame.png -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $shot) {
  $fails += "no frame.png (nothing was rendered)"
} elseif ($shot.Length -lt 1000) {
  $fails += "frame.png is only $($shot.Length) bytes"
}

if ($fails.Count -gt 0) { throw ("L1 FAIL: " + ($fails -join "; ")) }
Write-Host "LOVE Native Windows L1: window, rendering, input and clean exit verified"

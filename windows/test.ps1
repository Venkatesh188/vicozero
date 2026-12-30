# Tests VicoZero.exe on Windows: speech, startup, and the Right Ctrl key.
# Usage: powershell -File windows/test.ps1 -App C:\path\to\VicoZero -Speech speech.wav
param([Parameter(Mandatory)] [string]$App, [Parameter(Mandatory)] [string]$Speech, [string]$Screenshots = "screenshots")
$ErrorActionPreference = "Stop"
$exe = Join-Path (Resolve-Path $App) "VicoZero.exe"
New-Item -ItemType Directory -Force $Screenshots | Out-Null

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
}
"@

function Screenshot($name) {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $image = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    [System.Drawing.Graphics]::FromImage($image).CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $image.Save((Join-Path (Resolve-Path $Screenshots) "$name.png"))
}
function Check($ok, $what) {
    if (-not $ok) { Screenshot "failed"; throw "FAIL: $what" }
    Write-Host "ok: $what"
}
function OverlayVisible { [Win]::IsWindowVisible([Win]::FindWindow("VicoZero", "VicoZero")) }

# Speech. Start-Process, because PowerShell doesn't wait for programs without a console.
$out = New-TemporaryFile; $err = New-TemporaryFile
$p = Start-Process $exe -ArgumentList "--transcribe", "`"$(Resolve-Path $Speech)`"" -Wait -PassThru -NoNewWindow -RedirectStandardOutput $out -RedirectStandardError $err
$text = Get-Content $out -Raw
Write-Host "Transcript: $text $(Get-Content $err -Raw)"
Check ($p.ExitCode -eq 0) "transcribe exits cleanly"
Check ($text -match "meeting is on Monday" -and $text -match "review the budget") "transcript is right"

# Startup.
$running = Start-Process $exe -PassThru
try {
    for ($i = 0; $i -lt 40 -and -not (OverlayVisible); $i++) { Start-Sleep -Milliseconds 250 }
    Check (OverlayVisible) "overlay appears at startup"
    Start-Sleep 2; Screenshot "started"
    Start-Sleep 6
    Check (-not $running.HasExited) "still running after loading the model"
    Check (-not (OverlayVisible)) "overlay hides once ready"

    # Hold Right Ctrl. It shows "Listening" with a microphone, or an error message without one.
    [Win]::keybd_event(0xA3, 0x1D, 1, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 1200
    $reacted = OverlayVisible; Screenshot "holding-right-ctrl"
    [Win]::keybd_event(0xA3, 0x1D, 3, [UIntPtr]::Zero)
    Check $reacted "Right Ctrl brings up the overlay"
    Start-Sleep 4
    Check (-not $running.HasExited) "still running after dictating"
} finally {
    if (-not $running.HasExited) { $running.Kill() }
}
Write-Host "PASS"

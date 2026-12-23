# Read-only check for Windows 11 timer resolution and Brawlhalla PresentMon frame times.
# Usage: .\diagnose.ps1  (or .\diagnose.ps1 -SkipCapture)

param(
    [int]$Duration = 6,
    [int]$Delay = 4,
    [switch]$SkipCapture
)

$ErrorActionPreference = "Stop"

# Query current Windows kernel timer resolution
if (-not ("NtTimer.Api" -as [type])) {
    Add-Type -Namespace "NtTimer" -Name "Api" -MemberDefinition @"
[DllImport("ntdll.dll")]
public static extern int NtQueryTimerResolution(out uint Min, out uint Max, out uint Cur);
"@
}

[uint32]$minRes = 0
[uint32]$maxRes = 0
[uint32]$curRes = 0
[void][NtTimer.Api]::NtQueryTimerResolution([ref]$minRes, [ref]$maxRes, [ref]$curRes)
$curMs = $curRes / 10000.0

$os = Get-CimInstance Win32_OperatingSystem
$build = [int]$os.BuildNumber
$isWin11 = ($build -ge 22000)
$battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
$isLaptop = ($null -ne $battery)

$reg = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel" -ErrorAction SilentlyContinue
$globalTimer = "Not set (Windows default)"
if ($reg -and ($reg.PSObject.Properties.Name -contains "GlobalTimerResolutionRequests")) {
    $globalTimer = $reg.GlobalTimerResolutionRequests
}

$proc = Get-Process -Name "Brawlhalla" -ErrorAction SilentlyContinue | Select-Object -First 1
$procCim = Get-CimInstance Win32_Process -Filter "Name = 'Brawlhalla.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
$cmdLine = if ($procCim -and $procCim.CommandLine) { $procCim.CommandLine } else { "" }
$targetFps = 0
if ($cmdLine -match '-setfps\s+(\d+)') {
    $targetFps = [int]$Matches[1]
}

Write-Host "OS: $($os.Caption.Trim()) (Build $build)"
Write-Host ("Compatibility: {0} | {1}" -f $(if ($isWin11) { "Windows 11 (Build 22000+, fix applies)" } else { "Older than Windows 11 (Power Throttling timer ignore is Win 11+)" }), $(if ($isLaptop) { "Laptop (always play plugged into power, never on battery; fix is scoped to Brawlhalla.exe only)" } else { "Desktop" }))
Write-Host ("Timer resolution: {0:N3} ms (min {1:N3} ms, max {2:N3} ms)" -f $curMs, ($maxRes / 10000.0), ($minRes / 10000.0))
Write-Host "GlobalTimerResolutionRequests: $globalTimer"

if ($proc) {
    $procPath = ""
    try { $procPath = $proc.Path } catch { }
    if ($procPath) {
        Write-Host "Brawlhalla: running (PID $($proc.Id)) - $procPath"
    } else {
        Write-Host "Brawlhalla: running (PID $($proc.Id))"
    }
    if ($cmdLine) {
        Write-Host "Launch args: $cmdLine"
        if (($cmdLine -match '-setfps') -and ($cmdLine -notmatch '-triplebuffer')) {
            Write-Host "Warning: -setfps detected without -triplebuffer. Pair them (e.g. -triplebuffer -setfps 300)."
        } elseif ($cmdLine -notmatch '-setfps') {
            Write-Host "Note: -setfps not detected. Stock 60 FPS cap hides this issue."
        }
    }
} else {
    Write-Host "Brawlhalla: not running"
}

if ($SkipCapture) { exit 0 }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "Run PowerShell as Administrator for PresentMon capture (or pass -SkipCapture)."
    exit 1
}
if (-not $proc) {
    Write-Host "Open Brawlhalla and load into Training Room or a match first."
    exit 1
}

# Reuse PresentMon in %TEMP% or download the official release from Intel's GitHub
$pm = Get-ChildItem $env:TEMP -Filter "PresentMon-*-x64.exe" -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1

if ($pm) {
    $pmExe = $pm.FullName
} else {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $release = Invoke-RestMethod "https://api.github.com/repos/GameTechDev/PresentMon/releases/latest" -Headers @{ "User-Agent" = "brawlhalla-win11-timer-fix" }
    $asset = $release.assets | Where-Object { $_.name -match '^PresentMon-.*-x64\.exe$' } | Select-Object -First 1
    Write-Host "Downloading official Intel PresentMon from:"
    Write-Host "  $($asset.browser_download_url)"
    $pmExe = Join-Path $env:TEMP $asset.name
    Invoke-WebRequest $asset.browser_download_url -OutFile $pmExe -UseBasicParsing
}

$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$csv = Join-Path $env:TEMP "brawlhalla_pm_$stamp.csv"

Write-Host "Click back into Brawlhalla now. Capturing ${Duration}s after ${Delay}s delay..."
& $pmExe --process_name Brawlhalla.exe --delay $Delay --timed $Duration --terminate_after_timed --output_file $csv

$rows = @(Import-Csv $csv)
if ($rows.Count -lt 20) {
    Write-Host "Only captured $($rows.Count) frames. Make sure Brawlhalla is focused."
    exit 1
}

Write-Host "`nFrames: $($rows.Count)"
$rows | Group-Object PresentMode | ForEach-Object { Write-Host "  $($_.Name): $($_.Count)" }
Write-Host ""

$stats = @{}
$cols = @("MsBetweenPresents", "MsBetweenDisplayChange", "MsCPUBusy", "MsInPresentAPI", "MsGPUBusy", "MsUntilDisplayed")
foreach ($col in $cols) {
    $vals = @()
    foreach ($r in $rows) {
        if ($r.$col -and $r.$col -ne "NA") { $vals += [double]$r.$col }
    }
    if ($vals.Count -eq 0) { continue }

    $sorted = $vals | Sort-Object
    $last = $sorted.Count - 1
    $avg = ($sorted | Measure-Object -Average).Average
    $p50 = $sorted[[math]::Min($last, [int][math]::Round($sorted.Count * 0.50))]
    $p99 = $sorted[[math]::Min($last, [int][math]::Round($sorted.Count * 0.99))]
    $p999 = $sorted[[math]::Min($last, [int][math]::Round($sorted.Count * 0.999))]

    $stats[$col] = [PSCustomObject]@{ Sorted = $sorted; Avg = $avg; P50 = $p50; P99 = $p99; Max = $sorted[$last] }
    Write-Host ("{0,-22} avg={1,5:N2}ms  p50={2,5:N2}ms  p99={3,5:N2}ms  p99.9={4,5:N2}ms  max={5,5:N2}ms" -f $col, $avg, $p50, $p99, $p999, $sorted[$last])
}

$bp = $stats["MsBetweenPresents"]
$gpu = $stats["MsGPUBusy"]
$avgFps = 1000.0 / $bp.Avg
$p99Fps = 1000.0 / $bp.P99
$gpuAvg = if ($gpu) { $gpu.Avg } else { 0.0 }
$indFlipPct = 100.0 * (@($rows | Where-Object { $_.PresentMode -like '*Independent Flip*' }).Count) / $rows.Count
$sync0Pct = 100.0
if ($rows[0].PSObject.Properties.Name -contains "SyncInterval") {
    $sync0Pct = 100.0 * (@($rows | Where-Object { $_.SyncInterval -eq "0" }).Count) / $rows.Count
}
$coarsePct = 100.0 * (@($bp.Sorted | Where-Object { $_ -ge 13.5 -and $_ -le 17.5 }).Count) / $bp.Sorted.Count
$catchupPct = 100.0 * (@($bp.Sorted | Where-Object { $_ -lt 1.5 }).Count) / $bp.Sorted.Count

Write-Host ("`nAvg FPS: {0:N1} | P99 FPS: {1:N1} | 15.6ms bucket: {2:N1}% | <1.5ms frames: {3:N1}%" -f $avgFps, $p99Fps, $coarsePct, $catchupPct)

# Report PresentMode separately so muxless Optimus laptops still get a clear timer verdict
if ($indFlipPct -lt 50.0) {
    Write-Host "PresentMode note: Mostly DWM composed instead of Independent Flip (check fullscreen/overlays on desktop; can be normal on muxless laptops)."
}

$steady60 = ($bp.P50 -ge 15.8 -and $bp.P50 -le 17.5 -and $catchupPct -lt 2.0 -and $bp.P99 -lt 19.0)
$steadyMidCap = ($bp.Avg -ge 9.0 -and $bp.Avg -lt 13.5 -and ($bp.P99 - $bp.P50) -lt 4.5 -and $catchupPct -lt 2.0)
$timerStallPattern = ($coarsePct -ge 25.0 -or ($bp.P50 -ge 13.5 -and $bp.P50 -le 17.5)) -and ($bp.P50 -ge 14.5 -or $catchupPct -ge 2.0 -or ($bp.P99 - $bp.P50) -ge 2.0)

if ($sync0Pct -lt 50.0) {
    Write-Host "Verdict: V-SYNC ACTIVE (SyncInterval > 0). Turn V-Sync Off for Brawlhalla and re-test."
} elseif ($steady60 -and $targetFps -ge 90) {
    Write-Host "Verdict: EXTERNAL 60 FPS / 60 HZ LOCK (steady ~16.7 ms despite -setfps $targetFps; check Windows refresh rate, RTSS, or GPU cap)."
} elseif (($targetFps -gt 0 -and $targetFps -lt 90) -or $steady60) {
    Write-Host "Verdict: STOCK 60 FPS CAP (steady ~16.7 ms; set -triplebuffer -setfps 180/240/300/360 in launch options, then re-test)."
} elseif ($gpuAvg -lt 8.0 -and $timerStallPattern) {
    if ($indFlipPct -lt 50.0) {
        Write-Host "Verdict: AFFECTED (COMPOSED/UNFOCUSED - RETEST FULLSCREEN/FOCUSED; occluded windows are intentionally throttled by Win 11, or normal on muxless laptops)."
    } else {
        Write-Host "Verdict: AFFECTED (Windows 11 15.625 ms coarse timer stall detected; GPU is fine at $([math]::Round($gpuAvg, 2)) ms)."
    }
} elseif ($bp.Avg -lt 9.0 -and $bp.P99 -lt 13.5 -and $coarsePct -lt 10.0) {
    Write-Host "Verdict: HEALTHY (no coarse timer stall detected)."
} elseif ($steadyMidCap) {
    Write-Host "Verdict: STEADY 75-110 FPS CAP (no 15.6 ms timer stall detected)."
} elseif ($gpuAvg -ge 8.0 -or $gpuAvg -ge ($bp.Avg * 0.7)) {
    Write-Host "Verdict: GPU-BOUND (GPU render time is $([math]::Round($gpuAvg, 2)) ms, not a Windows timer stall)."
} else {
    Write-Host "Verdict: INCONCLUSIVE (make sure you were in Training Room or a match with -triplebuffer -setfps set)."
}

Write-Host "CSV saved: $csv"

# brawlhalla-win11-timer-fix

I am a software engineer and a 2400 peak Elo NA Brawlhalla player with 4,000+ hours, and I have tested tons of configs over the years. On Windows 11, Power Throttling can drop Brawlhalla's `-setfps` loop onto Windows' default 15.625 ms (64 Hz) timer. On my PC that turned a 0.31 ms GPU into 81.1 FPS (53.8 FPS P99) while Task Manager showed ~94% idle CPU.

Players regularly post on r/Brawlhalla and Steam about `-triplebuffer -setfps` turning sluggish on fast Windows 11 PCs and usually get told to disable EAC (`-noeac`), reinstall drivers, or run sketchy FPS packs. This fix uses one built-in Windows command (`powercfg /powerthrottling disable`) scoped only to `Brawlhalla.exe`. No registry edits, no reboot required, no game file edits, no DLLs, no `-noeac`, EAC/Ranked safe, and reversible in seconds.

## Test hardware and single-variable results

Both captures below were taken 7 minutes apart on the same Windows boot with **only** `powercfg /powerthrottling disable` changed (stock Windows `GlobalTimerResolutionRequests` unset, no reboot):
- CPU: Intel i5-12600K
- GPU: NVIDIA RTX 4060 Ti (8 GB, driver 621.47)
- RAM: 16 GB DDR4-3200
- Monitor: 2560x1440 280 Hz OLED
- OS / Game: Windows 11 Pro Build 26300 (26H2 GA), `-triplebuffer -setfps 360`, 100% `Hardware: Independent Flip`

Your exact FPS and GPU times will depend on your own hardware.

```text
MsBetweenPresents (lower is better, 1 # ~ 1 ms)

Avg      Before | ############         12.33 ms (81.1 FPS)
         After  | ###                   2.78 ms (360.1 FPS)

P50      Before | ###############      15.48 ms
         After  | ###                   2.97 ms

P99      Before | ###################  18.58 ms (53.8 FPS)
         After  | #####                 5.20 ms (192.4 FPS)

Max      Before | #################### 19.51 ms
         After  | ###########          10.79 ms

GPU Busy Before | .                     0.31 ms
         After  | .                     0.25 ms
```

That dropped median frame time from 15.48 ms down to 2.97 ms (~12.5 ms less wait between fresh frames hitting the screen, with 0.28 ms display latency). In my experience, the game now has both smooth, consistent FPS and noticeably faster, crisper inputs instead of feeling heavy or delayed. After alt-tabbing and playing 2 full matches with only `powercfg` applied, a follow-up 6-second capture still held `357.9 FPS` avg (`2.79 ms`, `158.2 FPS` P99, only 2 isolated hitch frames out of 2,145).

## What is happening (and why it happens)

At 360 FPS the game needs a frame every 2.78 ms. Because the GPU finishes in ~0.25 ms, Adobe AIR's `-setfps` loop calls `Sleep(1)` between frames.

Two documented Windows changes stack together here:
- Starting in **Windows 10 version 2004**, Microsoft scoped [`timeBeginPeriod`](https://learn.microsoft.com/en-us/windows/win32/api/timeapi/nf-timeapi-timebeginperiod) per process instead of system-wide.
- Starting in **Windows 11 (21H2, Build 22000+)**, Microsoft added [`PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION`](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-setprocessinformation), allowing Windows Power Throttling to ignore a process's timer requests by default to save power.

When Windows stops honoring the 1.000 ms timer request inside `Brawlhalla.exe` (traced on my NVIDIA PC to `nvwgf2umx.dll` inside `DXGI::Present`), `Sleep(1)` oversleeps to the next 15.625 ms (64 Hz) tick, wakes up late, fires a ~0.7 ms catch-up frame, and oversleeps again.

Power Throttling is ON by default on stock Windows 11 PCs (`powercfg /powerthrottling list` starts empty) and is hard to spot without PresentMon because Task Manager still shows low CPU/GPU usage and normal temps. Because Windows 11 dynamically toggles timer throttling based on window visibility, occlusion, and focus state, alt-tabbing between queues or switching game states can flip `Brawlhalla.exe` onto the 15.625 ms tick mid-session, while `Alt + Enter` resets the window/swapchain and temporarily snaps it back. That can explain why the game sometimes feels crisp for a match or two and then suddenly feels heavy or sluggish (separate from server rollback or long-session Adobe AIR RAM growth). HARMAN engineers have also acknowledged a related Windows low-load run-loop timing issue in Adobe AIR (`airsdk/Adobe-Runtime-Support` Issues #307 and #1857).

## Quick fix

> **Warning (read before running):** These steps use Administrator PowerShell, which is the highest privilege level on Windows. Follow the steps closely and double-check the exact text you paste. Feel free to scan this repo and `diagnose.ps1` with an AI or security scanner first. Current benchmarks are from my PC only (N=1); my game feels great after applying it, but you run these commands at your own risk and I am not responsible for any issues on your computer.

### Before you start (required settings)

- Laptops: Always play plugged into wall power (charging), never on battery.
- Steam launch options: Right-click Brawlhalla in Steam -> Properties -> Launch Options -> paste `-triplebuffer -setfps <target>` using an even multiple of 60 above your monitor refresh rate (for example `180` for 144/165 Hz, `300` for 240 Hz, `360` for 280/360 Hz). Modern 64-bit Brawlhalla renamed `-framefixunbounded` to `-triplebuffer`. Always pair them, skip `1000`, and never use `-noeac`.
- Display mode: Play in Fullscreen so Windows uses `Hardware: Independent Flip` (skips extra desktop lag).
- Steam background GPU load: In Steam -> Settings -> Interface, turn Off "Enable GPU accelerated rendering in web views".

### NVIDIA Control Panel settings (`Brawlhalla.exe`)

Set these under **Manage 3D settings -> Program Settings -> `Brawlhalla.exe`** (leave Global Power Management on `Normal` so your GPU still idles cool outside the game):

| Setting | Value | Why |
| :--- | :--- | :--- |
| Power management mode | Prefer maximum performance | Keeps GPU clocks locked (no downclocking between light 2D frames) |
| Low Latency Mode | On | Caps pre-rendered frames to 1 without Ultra's pacing quirks |
| Vertical sync | Off | Lets `-triplebuffer -setfps` pace freely with zero V-Sync delay |
| Max Frame Rate | Off | Prevents fighting Brawlhalla's own `-setfps` limiter |
| Preferred refresh rate | Highest available | Locks your monitor to its max Hz |
| Threaded optimization | Auto (Global) | Avoids extra driver thread overhead on Adobe AIR's main loop |
| Triple buffering | Off | NVCP's option is OpenGL-only (unrelated to `-triplebuffer`) |
| Texture filtering - Quality / FXAA | High performance / Off | Lowest GPU overhead and cleanest image |

G-SYNC / VRR note: For fixed high-refresh play, uncheck G-SYNC in NVIDIA Control Panel **before** turning Adaptive-Sync off on your monitor OSD, otherwise the driver can keep a stale VRR flag active. (AMD and Intel GPU users: use the same basics in your driver software, with V-Sync Off, no driver FPS cap, and FreeSync/Adaptive-Sync Off if playing fixed refresh.)

### Apply the fix

No registry edits and no reboot needed.

1. Close Brawlhalla.
2. Press the Windows key, type **PowerShell**, right-click **Windows PowerShell**, and click **Run as administrator** (the window title bar should say `Administrator: Windows PowerShell`).
3. If Steam is in the default `C:` folder, paste these 2 lines and press **Enter** (if Windows Terminal warns about pasting multiple lines, click **Paste anyway**, then press **Enter**):

```powershell
powercfg /powerthrottling disable /path "C:\Program Files (x86)\Steam\steamapps\common\Brawlhalla\Brawlhalla.exe"
powercfg /powerthrottling list
```

Line 1 prints nothing when it succeeds; line 2 confirms it took. You should see:

```text
Battery Usage Settings By App
=============================

Application: C:\Program Files (x86)\Steam\steamapps\common\Brawlhalla\Brawlhalla.exe
        Never On
```

Once you see `Brawlhalla.exe` with `Never On`, reopen Brawlhalla. If nothing prints underneath `Battery Usage Settings By App`, either PowerShell was not opened as Administrator or Brawlhalla is on another drive (use the auto-detect block below).

Installed on another drive (`D:`, `E:`, etc.)? Paste this auto-detect version instead (finds any Steam library automatically, works whether the game is open or closed):

```powershell
$steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
if (-not $steam) { $steam = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath }
$libs = @()
if ($steam) {
    $steam = $steam -replace '/', '\'
    $libs += $steam
    $vdf = [IO.Path]::Combine($steam, 'steamapps\libraryfolders.vdf')
    if (Test-Path $vdf) {
        $libs += [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
    }
}
$exe = $libs | ForEach-Object { [IO.Path]::Combine($_, 'steamapps\common\Brawlhalla\Brawlhalla.exe') } | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $exe) { throw 'Brawlhalla.exe not found. Set $exe manually to your full path.' }
powercfg /powerthrottling disable /path "$exe"
if ($LASTEXITCODE -ne 0) { throw "powercfg failed (exit $LASTEXITCODE). Re-run PowerShell as Administrator." }
Write-Host "`nApplied Power Throttling exemption for: $exe"
powercfg /powerthrottling list
Write-Host "Done. Reopen Brawlhalla (no reboot needed)."
```

Laptop users: Always game plugged into wall power, never on battery. Because this only exempts `Brawlhalla.exe` (no global registry edit), Windows goes back to its normal 15.625 ms idle timer as soon as you close the game.

### Undo the fix

Open **Windows PowerShell as administrator**, paste these 2 lines, and press **Enter** (if Brawlhalla is on another drive like `D:` or `E:`, run `powercfg /powerthrottling list` first to see your exact path and swap it into line 1):

```powershell
powercfg /powerthrottling reset /path "C:\Program Files (x86)\Steam\steamapps\common\Brawlhalla\Brawlhalla.exe"
powercfg /powerthrottling list
```

Success on Undo means `Brawlhalla.exe` is gone from the list (if you have no other apps listed, `Battery Usage Settings By App` will print empty with nothing underneath it). Reopen Brawlhalla and you are back to stock Windows defaults.

## Optional: test your PC before and after

Want to check if your PC actually has this bug (or compare before and after numbers) without changing any settings?

1. Download [`diagnose.ps1`](diagnose.ps1) (click the file, then click the download button so it saves to your `Downloads` folder).
2. Open Brawlhalla and load into **Training Room** or a match (menus don't reflect real in-match load).
3. Open **Windows PowerShell as administrator** and run:

```powershell
cd ~\Downloads
powershell -ExecutionPolicy Bypass -File .\diagnose.ps1
```

4. Click straight back into Brawlhalla when prompted, stay in-game for about 10 seconds, then Alt-Tab back to PowerShell to read your FPS, P99 FPS, GPU time, and verdict. If Intel PresentMon is not in `%TEMP%`, it prints the official `github.com/GameTechDev/PresentMon` release URL before downloading it and saves a timestamped CSV (`brawlhalla_pm_yyyyMMdd_HHmmss.csv`) so repeat runs never overwrite earlier traces.

It is strictly read-only and changes zero settings. Add `-SkipCapture` at the end if you only want to check Windows compatibility and timer settings without running PresentMon.

## Full PresentMon & kernel trace (for developers)

Single-variable A/B traces on the same Windows boot (`-triplebuffer -setfps 360`, 100% `Hardware: Independent Flip`, `SyncInterval = 0`, `GlobalTimerResolutionRequests` unset):

| Metric | Before (485 frames, 5.96s) | After `powercfg` alone (2,159 frames, 5.99s) |
| :--- | :--- | :--- |
| MsBetweenPresents avg | 12.33 ms (81.1 FPS) | 2.78 ms (360.1 FPS) |
| MsBetweenPresents P50 | 15.48 ms | 2.97 ms |
| MsBetweenPresents P99 | 18.58 ms (53.8 FPS) | 5.20 ms (192.4 FPS) |
| MsBetweenPresents P99.9 | 19.51 ms (51.3 FPS) | 9.91 ms (100.9 FPS) |
| MsBetweenPresents max | 19.51 ms | 10.79 ms |
| Frames in 13.5-17.5 ms coarse bucket | 71.1% | 0.0% |
| MsCPUBusy avg / P50 / max | 12.19 / 15.32 / 19.45 ms | 2.71 / 2.91 / 10.74 ms |
| MsGPUBusy avg / max | 0.31 / 0.59 ms | 0.25 / 0.44 ms |
| MsUntilDisplayed avg / P50 | 0.41 / 0.41 ms | 0.28 / 0.28 ms |

Raw consecutive frames from [`data/before.csv`](data/before.csv) show frame pacing locking onto the 15.625 ms clock tick with a 0.69 ms catch-up frame in between:

```text
TimeInMs   MsBetweenPresents   MsCPUBusy   MsGPUBusy   MsUntilDisplayed
4206.46    15.35 ms            15.16 ms    0.29 ms     0.37 ms
4222.10    15.64 ms            15.52 ms    0.31 ms     0.49 ms
4238.16    16.06 ms            15.90 ms    0.28 ms     0.31 ms
4253.62    15.46 ms            15.37 ms    0.31 ms     0.55 ms
4254.30     0.69 ms             0.55 ms    0.33 ms     0.44 ms
4269.45    15.14 ms            14.90 ms    0.30 ms     0.40 ms
4285.23    15.78 ms            15.65 ms    0.29 ms     0.46 ms
```

The `100% Hardware: Independent Flip` PresentMon CSVs (`data/before.csv` vs. `data/after.csv`) are the primary foreground proof (terminal-run `powercfg /energy` and `NtQueryTimerResolution` can differ in window focus/occlusion). After enabling `powercfg`, `powercfg /energy /duration 15` identified the exact in-process `10000` (1.000 ms) caller stack inside `Brawlhalla.exe` (Steam Overlay was disabled in Steam UI; Valve still injects `GameOverlayRenderer64.dll` as a `Present` pass-through hook, identical across Before and After):

```text
Platform Timer Resolution: Outstanding Timer Request
  Requested Period:        10000 (1.000 ms)
  Requesting Process Path: ...\Steam\steamapps\common\Brawlhalla\Brawlhalla.exe
  Calling Module Stack:
    ntdll.dll
    kernel32.dll
    nvwgf2umx.dll
    d3d11.dll
    dxgi.dll
    GameOverlayRenderer64.dll
    Adobe AIR.dll
    atlthunk.dll
    user32.dll
    Adobe AIR.dll
```

Raw traces: [`data/before.csv`](data/before.csv) and [`data/after.csv`](data/after.csv).

## Notes

- Windows 11 introduced `PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION` in Build 22000 (21H2). This N=1 capture is verified on Build 26300 (26H2 GA, Intel i5-12600K, RTX 4060 Ti) and needs retail 24H2/25H2 plus AMD/Intel GPU verification.
- Because `nvwgf2umx.dll` issued the observed `1.000 ms` request on NVIDIA, AMD and Intel GPU testers who see `AFFECTED` are especially encouraged to report in GitHub Issues whether `powercfg /powerthrottling disable` alone fixes them, and if not, to check `powercfg /energy /duration 15`.
- Major Windows 11 feature upgrades (for example 24H2 -> 26H2) can clear the `powercfg /powerthrottling list` database; re-run Apply after annual OS feature updates.
- Dual-monitor Windows 11 setups with MPO often report `Hardware Composed: Independent Flip`, which is still normal Independent Flip. Hardware-specific issues like 8K Hz USB polling / Core 0 DPC audio crackle or DWM `Composed: Flip` are separate from this timer bug.

## Engine fix for Blue Mammoth Games

If `Brawlhalla.exe` (or a native launcher/ANE shim) opts out of Windows 11 timer throttling on startup via [`SetProcessInformation`](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-setprocessinformation) and defensively calls `timeBeginPeriod(1)` (so AMD and Intel GPUs are guaranteed a 1 ms timer even if their D3D11 driver does not request one), players would not need `powercfg` workarounds:

```cpp
#include <windows.h>
#include <timeapi.h>

#ifndef PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION
#define PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION 0x4
#endif

// Build 22000+ (Win 11); returns ERROR_INVALID_PARAMETER on Win 10
// (fall back to EXECUTION_SPEED only on Win 10). Calling
// SetProcessInformation(ProcessPowerThrottling) twice resets earlier flags,
// so bitwise-OR both flags in a single ControlMask.
PROCESS_POWER_THROTTLING_STATE state = {};
state.Version     = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
state.ControlMask = PROCESS_POWER_THROTTLING_EXECUTION_SPEED |
                    PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION;
state.StateMask   = 0;
SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &state, sizeof(state));
timeBeginPeriod(1); // pair with timeEndPeriod(1) on exit
```

Because Brawlhalla runs on 64-bit Adobe/HARMAN AIR, Option 1 above can be called from BMG's native launcher or an ANE without touching the AIR runtime itself. Replacing `Sleep()` inside the `-setfps` pacer with `CreateWaitableTimerExW(..., CREATE_WAITABLE_TIMER_HIGH_RESOLUTION)` plus a short `QueryPerformanceCounter` spin-wait avoids `timeBeginPeriod(1)` completely, though it may require a HARMAN AIR runtime change if the pacer lives inside AIR.

MIT License.

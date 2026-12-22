# Vitals — Design Document

**Status:** Approved
**Date:** 2026-12-22
**Project location:** `/Users/ganesh/.gemini/antigravity/scratch/Vitals`
**App name:** `Vitals`

---

## Intent & Why

Provide a lightweight, native macOS menu bar utility for spotting and stopping two common everyday annoyances without opening Activity Monitor or running `lsof` in a terminal:

1. **Runaway apps & background processes** consuming sustained CPU, memory, or energy.
2. **Leftover local dev servers / processes** holding onto TCP listening ports.

Because the tool exists to watch resource usage, it must itself have near-zero CPU, memory, and battery footprint.

---

## Goals, Non-Goals & Anti-Goals

### Goals
- Native macOS menu bar popover with two focused views: **Resources** (CPU, Memory, estimated Energy Impact) and **Ports** (active TCP listening sockets owned by the current user), plus lightweight **Settings / Alerts**.
- **Both** on-demand live inspection (fast refresh while the popover is open) **and** low-overhead periodic background checks while the Mac is awake.
- Background macOS notifications **only** for sustained **CPU, memory, or energy** spikes, with hysteresis to avoid noisy false alarms.
- One-click inspection (PID, name, bundle ID/executable path, command line where readable, bound address/port) and safe process termination (graceful quit first, explicit Force Kill fallback).
- Persistent ignore list, alert cooldown, and temporary snooze/mute so notifications stay useful.
- Zero external runtime dependencies; builds cleanly on macOS with Swift Command Line Tools (no full Xcode project required).

### Non-Goals (v1)
- Lingering-port background alerts (explicitly excluded by the user — ports are inspected live in the popover).
- Killing root-owned or other users' processes (`sudo` / privileged helper tool).
- Historical graphs, multi-day telemetry persistence, or cloud sync.
- Network traffic/bandwidth monitoring, GPU utilization per process, or disk SMART diagnostics.
- App Store sandboxing (the app needs `libproc` inspection and signal sending outside App Sandbox).

### Anti-Goals (failures even if it technically works)
- Spawning `ps`, `top`, or `lsof` subprocesses on a background timer.
- Becoming a noticeable CPU or battery consumer itself (idle overhead should remain negligible).
- Spamming notifications for brief compiles, browser page loads, or processes the user already ignored.
- Accidentally letting a single misclick terminate `Vitals` itself or critical macOS system processes.

---

## Constraints

- **Target machine:** Apple Silicon (`arm64`), macOS 27.2.1.
- **Toolchain:** Swift 6.1.2 via `/Library/Developer/CommandLineTools` (no full `Xcode.app` assumed).
- **Packaging:** `UNUserNotificationCenter` requires a real `.app` bundle with `Info.plist` (`CFBundleIdentifier`, `LSUIElement = true`) and code signing (ad-hoc `codesign --force --sign -`).
- **Apple API limits:**
  - Activity Monitor's exact "Energy Impact" formula is private/undocumented; ProcBar computes an explicit, transparent **estimated energy score** from documented `proc_pid_rusage` (`RUSAGE_INFO_V4`) counters.
  - Unprivileged `libproc` calls (`proc_pidinfo`, `proc_pid_rusage`, `PROC_PIDLISTFDS`) only return full details/sockets for processes owned by the current user (plus limited visibility into others). This matches the non-root goal.
- **Verified SDK symbols** (checked in `MacOSX.sdk`):
  - `PROC_PIDTASKALLINFO`, `PROC_PIDLISTFDS`, `PROX_FDTYPE_SOCKET`, `PROC_PIDFDSOCKETINFO`, `TSI_S_LISTEN` (`<sys/proc_info.h>`)
  - `RUSAGE_INFO_V4`, `ri_phys_footprint`, `ri_pkg_idle_wkups`, `ri_diskio_bytesread`, `ri_diskio_byteswritten` (`<sys/resource.h>`)

---

## Approaches Considered

| Approach | Summary | Trade-offs | Decision |
|---|---|---|---|
| **A. Pure native SwiftUI + `libproc` everywhere** | SwiftPM executable bundled as `.app`; native `libproc` / `proc_pid_rusage` / `PROC_PIDFDSOCKETINFO` for CPU, RAM, energy, **and** TCP listening ports. Zero subprocess spawning. | Slightly more C-interop code (~80–120 lines) to read socket structs and `sysctl` `KERN_PROCARGS2` command lines; best performance, instant popover open, rock-solid against CLI output changes. | **Picked by user** |
| **B. SwiftUI + `libproc` for metrics, `lsof` for ports** | Same `.app` bundle and native periodic monitoring, shelling out to `lsof -iTCP -sTCP:LISTEN -P -n` only when the popover opens. | Simpler socket parsing, but spawns a subprocess and adds ~50–150 ms latency on popover open and couples parsing to `lsof` output formatting. | Rejected |
| **Electron / Tauri** | Web tray popover + Node/Rust backend. | Electron burns ~100–250 MB RAM just to watch RAM hogs; Tauri adds heavy Rust/Node build deps when Swift 6.1.2 is already installed. | Dropped |
| **Separate launch-agent daemon + UI** | Split monitoring into a headless daemon communicating over XPC/IPC. | Unnecessary complexity for a single menu bar app that already runs cleanly in one tiny process. | Dropped |

---

## Design (User Decisions & Proposed Defaults)

### User-Decided
- **Product:** Menu bar resource & port watcher with one-click inspect and quit/kill.
- **App name:** `Vitals` (`local.vitals.app`).
- **Mode:** Both lightweight periodic background checks (with notifications) **and** on-demand live popover inspection.
- **Alerts:** CPU, memory, and energy alerts **only** (no lingering-port alerts).
- **Process scope:** **Resources** (and **Ports**) show **only processes owned by the current user (`uid == getuid()`)**. Non-owned / system processes (such as `WindowServer` or root daemons) are excluded so every row has full readable metrics and actionable controls.
- **Architecture:** Option A — pure native SwiftUI + `libproc` for everything, packaged as a SwiftPM-built `.app` bundle.
- **UX & Visual Direction:**
  - **Layout B — Unified Dashboard** popover (single calm overview: metrics strip, Attention section when active or calm note when quiet, Ports preview, Top Processes preview, `All ›` drill-in views with back navigation, and `⚙` Settings view).
  - **Palette B2 — Fjord Slate** (minimal Nordic, adaptive Light & Dark Mode) with **Glacier Blue** (`#7CC4FA` dark, 8.8:1 WCAG AAA contrast; paired with Baltic Navy `#184E77` light, 8.1:1) instead of orange/red for alerts.
  - **Motif F1 — Monoline Fish** geometric Nordic emblem in the menu bar and popover header; calm frost/ink normally, switches to Glacier Blue / Baltic Navy + subtle dot when an alert is active.

### Proposed Defaults *(calls made by assistant, subject to user override at approval)*
- **App name / bundle ID:** `Vitals` / `local.vitals.app`
- **Cadence:**
  - Background monitor: every **10 seconds** when awake; **30 seconds** when Low Power Mode is enabled (`ProcessInfo.processInfo.isLowPowerModeEnabled`); **paused** when the display sleeps (`NSWorkspace.screensDidSleepNotification`) and resumed on wake (`NSWorkspace.screensDidWakeNotification`).
  - Foreground popover open: **2 seconds** live refresh for both resources and ports (plus instant refresh on open and manual refresh button).
  - Listening ports are **not** scanned during background ticks (only when the popover is open or refreshed), keeping idle cost even lower since port alerts are out of scope.
- **Default alert thresholds & hysteresis (user-editable in Settings):**
  - **Sustained CPU:** ≥ **80%** of a single core (i.e. `80.0` on standard Activity Monitor 0–`100 * cores` scale).
  - **Memory footprint:** ≥ **4.0 GB** physical footprint (`ri_phys_footprint`).
  - **Estimated Energy:** ≥ **80** energy score (initial calibration noted under "Left to the builder").
  - **Hysteresis (elapsed duration, not sample count):** a metric must stay continuously above threshold for at least **30 seconds** of wall-clock time *and* across at least **2 consecutive samples**. This behaves consistently across the 10s background cadence, 30s Low Power Mode cadence, and 2s foreground popover cadence (never firing in 6s while the popover is open).
  - **Combined alerts (no double-alerting):** if a process breaches multiple metrics on the same evaluation (e.g., CPU ≥ 80% *and* Energy ≥ 80), `AlertEngine` emits **one combined notification** listing all breached reasons (e.g. `"High CPU (112%) & Energy (~118)"`) with a single shared **10-minute per-process cooldown**.
  - **Active alert badge:** the menu bar icon shows a subtle alert indicator when one or more processes have an active alert. It **auto-clears** when the offending process exits or drops back below threshold, and also clears immediately if the user dismisses or ignores it.
  - **Global snooze:** quick menu options for `1 hour`, `Until tomorrow`, or `Pause alerts`.
- **Termination safety:**
  - All listed processes are owned by `getuid()`.
  - Hard-blocked (never killable from Vitals): `Vitals` itself (`getpid()`), PID `0`/`1`, and critical system daemons if encountered.
  - `Finder` (which is user-owned and relaunchable) is allowed **only with an explicit confirmation prompt** warning that Finder will relaunch.
  - **Quit** tries `NSRunningApplication(processIdentifier: pid)?.terminate()` for GUI apps, else `kill(pid, SIGTERM)`.
  - **Force Kill** is always a separate, explicit user action (`kill(pid, SIGKILL)`) with confirmation.
  - After sending a signal, trigger an accelerated refresh (~0.5s later) to confirm exit and update the UI cleanly.
- **Ignore list matching & persistence *(recommended default)*:**
  - Stored in `UserDefaults` (JSON-encoded rules) and editable/removable in **Settings**.
  - For normal GUI `.app` bundles: match by **`bundleIdentifier`** (e.g. `com.spotify.client`).
  - For shared runtimes/interpreters (`node`, `python`, `python3`, `ruby`, `java`, `bun`, `deno`, `go`, `bash`, `zsh`, `sh`, etc.): match by **`executableName` + first non-flag script/arg substring** when argv is readable (e.g. `node` + `vite`, `python3` + `train.py`), falling back to executable path/name if argv isn't available. This keeps clicking **Ignore** on one noisy script from silencing unrelated future scripts.
  - Settings allows toggling/editing a rule's optional `argContains` field to widen or narrow it anytime.

---

## Architecture & Module Breakdown

```
Vitals/
├── Package.swift
├── scripts/
│   └── build-app.sh              # swift build -c release + .app bundle + Info.plist + ad-hoc codesign
├── Sources/
│   ├── VitalsCore/               # Pure Swift + libproc logic (unit-testable, no SwiftUI dependency)
│   │   ├── Models.swift          # ProcessSnapshot, ProcessMetrics, ListeningPort, AlertRule, Thresholds
│   │   ├── SystemSampler.swift   # libproc sampler (PIDs, rusage_info_v4, proc_taskallinfo, KERN_PROCARGS2)
│   │   ├── PortScanner.swift     # PROC_PIDLISTFDS + PROC_PIDFDSOCKETINFO TCP TSI_S_LISTEN scanner
│   │   ├── MetricsCalculator.swift # Delta CPU %, memory bytes, estimated energy score (pure functions)
│   │   ├── AlertEngine.swift     # Hysteresis tracker, cooldowns, snooze, ignore-list matching (pure state machine)
│   │   ├── ProcessController.swift # Ownership & protection checks, terminate/SIGTERM/SIGKILL
│   │   └── SettingsStore.swift   # Codable thresholds + ignore rules backed by UserDefaults
│   └── VitalsApp/                # SwiftUI MenuBarExtra + AppKit lifecycle + notifications
│       ├── VitalsApp.swift       # @main, MenuBarExtra(.window), sleep/wake & LPM observers
│       ├── MonitorController.swift # ObservableObject coordinating background/foreground timers & UI state
│       ├── NotificationService.swift # UNUserNotificationCenter permission, categories (Quit/Ignore), actions
│       └── Views/
│           ├── VitalsTheme.swift       # Adaptive Fjord Slate / Glacier Blue palette + Nordic tokens
│           ├── FishMarkView.swift      # F1 Monoline Fish SwiftUI Shape + NSImage menu bar renderer
│           ├── PopoverRootView.swift   # Navigation shell (Dashboard / Resources / Ports / Settings)
│           ├── DashboardView.swift     # Unified Layout B overview (metrics, Attention, Ports, Top)
│           ├── ResourcesView.swift     # Full searchable/sortable user process list + expand actions
│           ├── PortsView.swift         # Full searchable local TCP ports list + copy/open/quit actions
│           └── SettingsView.swift      # Thresholds, snooze controls, editable scoped ignore rules
└── Tests/
    └── VitalsCoreTests/
        ├── MetricsCalculatorTests.swift
        ├── AlertEngineTests.swift
        ├── ProcessControllerTests.swift
        └── PortScannerIntegrationTests.swift
```

### Key Technical Details

1. **Process & Host Sampling (`SystemSampler.swift`):**
   - `proc_listallpids(nil, 0)` to size buffer (+ headroom), then fetch active PIDs and filter strictly to `uid == getuid()`.
   - For each user-owned PID:
     - `proc_pidinfo(pid, PROC_PIDTASKALLINFO, ...)` for `uid`, `ppid`, start time, and process name (`pbi_name` / `pbi_comm`).
     - `proc_pid_rusage(pid, RUSAGE_INFO_V4, &rusage)` for `ri_user_time`, `ri_system_time`, `ri_phys_footprint`, `ri_pkg_idle_wkups`, `ri_diskio_bytesread`, `ri_diskio_byteswritten`.
     - Note: Mach time units on Apple Silicon are converted to nanoseconds using `mach_timebase_info` (computed once at startup).
     - Executable path via `proc_pidpath`; full argv via `sysctl([CTL_KERN, KERN_PROCARGS2, pid])` fetched lazily/cached per `(pid, startTime)` so background ticks don't repeatedly read argv buffers.
     - GUI app metadata (`localizedName`, `bundleIdentifier`, `icon`) via `NSRunningApplication(processIdentifier:)` cached on the app side.
   - **Header system totals (Mach host APIs):** `host_statistics64` with `HOST_CPU_LOAD_INFO` (delta ticks normalized `0–100%` of total machine capacity) and `HOST_VM_INFO64` (used vs. total physical memory from `ProcessInfo.processInfo.physicalMemory`), keeping the header summary honest even though the process list shows only user-owned processes.

2. **CPU %, Memory, and Estimated Energy (`MetricsCalculator.swift`):**
   - First sample establishes a baseline (CPU delta = `0%`, energy = `0`) — never fires alerts on the very first tick.
   - For a PID present in both previous and current samples with positive elapsed wall time `dt` (seconds) and matching process identity (`pid` + `startTime` to guard against PID reuse):
     - `cpuPercent = ((ΔuserNs + ΔsysNs) / (dt * 1e9)) * 100.0` (standard Activity Monitor scale: 100% = 1 full core).
     - `memoryBytes = ri_phys_footprint`.
     - `wakeupsPerSec = Δri_pkg_idle_wkups / dt`.
     - `ioBytesPerSec = (ΔdiskRead + ΔdiskWrite) / dt`.
     - `estimatedEnergy = cpuPercent + (wakeupsPerSec * wakeupWeight) + ((ioBytesPerSec / 1_048_576.0) * ioMBWeight)` (weights defined as named constants; documented in UI tooltip as an estimate).
   - Negative deltas (counter wrap or PID reuse) reset the baseline for that PID cleanly instead of spiking.

3. **Listening Port Scanning (`PortScanner.swift`):**
   - Only invoked when popover is open or user clicks Refresh (and in tests).
   - Iterates user-owned PIDs (`uid == getuid()`).
   - Calls `proc_pidinfo(pid, PROC_PIDLISTFDS, ...)` (resizing buffer on overflow).
   - Filters `proc_fdtype == PROX_FDTYPE_SOCKET`.
   - Calls `proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, ...)` and keeps only `soi_kind == SOCKINFO_TCP` where `soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN`.
   - Extracts port (`ntohs` of `insi_lport`), IP family (`INI_IPV4` / `INI_IPV6`), formatted bind address (`127.0.0.1`, `::1`, `0.0.0.0`, `::`, etc.).
   - Deduplicates `(pid, port, family, address)` cleanly so dual-stack or inherited sockets don't clutter the list.

4. **Alerting (`AlertEngine.swift`):**
   - Pure state machine: `evaluate(metrics: [ProcessMetrics], now: Date, settings: AlertSettings) -> AlertEvaluation` (returning both newly fired `[AlertEvent]` and current `activeAlerts`).
   - Tracks per-process identity (`pid` + `startTime`) breach start timestamp (`firstBreachedAt: Date`) and `breachSamples: Int` independently for `.cpu`, `.memory`, and `.energy`.
   - Fires only when `now.timeIntervalSince(firstBreachedAt) >= settings.sustainedDurationSeconds` (default `30s`) AND `breachSamples >= 2`.
   - Combines all currently eligible breached metrics for a given process into **one** `AlertEvent` with a single shared per-process cooldown (`10 min` default).
   - Resets a metric's breach state immediately when it drops below threshold (or the process exits).
   - Suppresses alerts when globally snoozed or when matched by an ignore rule (`bundleIdentifier` exact match, or executable name/path + optional `argContains` match for shared runtimes).
   - Updates `activeAlerts` automatically on every tick so the menu bar badge clears as soon as a process recovers or exits, plus supports explicit user dismiss (`dismiss(processKey:)`) or ignore.

5. **Notifications (`NotificationService.swift`):**
   - Requests `.alert`, `.sound` authorization gently on first launch (or via an inline banner if denied).
   - Registers notification category `VITALS_ALERT` with actions:
     - `QUIT` ("Quit App/Process") — invokes the same safe termination path as the popover.
     - `IGNORE` ("Ignore Process") — appends process rule to `SettingsStore`.
   - Uses `UNUserNotificationCenterDelegate` so notifications still display cleanly if appropriate and actions route back to `MonitorController`.
   - App handles graceful degradation if launched directly via `swift run` (without `.app` bundle, where `UNUserNotificationCenter.current()` can assert/fail — guard on `Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"`).

6. **Visual Design System & Navigation (`VitalsTheme.swift`, `FishMarkView.swift`, `DashboardView.swift`):**

   **Adaptive Nordic Palette (B2 · Fjord Slate + Glacier Blue):**

   | Token | Dark Mode | Light Mode | Notes |
   |---|---|---|---|
   | `surface` | `#1A1F24` | `#F3F6F8` | Popover background |
   | `ink` | `#E6EAED` | `#161B20` | Primary text |
   | `hairline` | `#E6EAED` @ 8% | `#DCE2E8` | 1pt dividers, metric rules |
   | `cpuAccent` | `#84B9AA` | `#356E61` | Glacial sage / forest pine |
   | `portAccent` | `#8DC2B3` | `#2B6456` | Monospace port numbers |
   | `memoryAccent` | `#96ADC2` | `#4D6A80` | Slate mist |
   | `alertAccent` | `#7CC4FA` (Glacier Blue) | `#184E77` (Baltic Navy) | 8.8:1 dark / 8.1:1 light AAA |
   | `alertSurface` | `#202E3A` | `#E1EDF6` | Tinted alert card bg |
   | `alertBorder` | `#7CC4FA` @ 40% | `#9CC2DF` | Subtle 1pt border |
   | `alertBtnFg` | `#0F171F` | `#F3F6F8` | High-contrast text on `alertAccent` button |

   **F1 Monoline Fish Mark:**
   - Single-line vector path (`viewBox 0 0 28 16`):
     - Body: `M2 8 C6 2.5, 14 2, 19.5 8 C14 14, 6 13.5, 2 8 Z`
     - Tail: `M19.5 8 L25.5 3.5 L24 8 L25.5 12.5 Z`
     - Eye: circle at `(8, 7.2)` radius `0.95`
   - Menu bar renders as an `NSImage` template when calm (adapts automatically to macOS menu bar appearance), and non-template Glacier Blue / Baltic Navy with a small circular alert dot when one or more alerts are active.

   **Unified Dashboard (Layout B) Layout Sketch:**
   ```
   ┌──────────────────────────────────────────┐
   │ ><> Vitals                         ↻  ⚙  │
   │ ──────────────────────────────────────── │
   │  CPU          MEMORY       ALERTS        │
   │  19%          12.1G        1             │
   │  ────         ──────       ──────        │
   │ ──────────────────────────────────────── │
   │  ATTENTION                          42s  │
   │  ┌────────────────────────────────────┐  │
   │  │ Chrome Helper     [Ignore] [Quit]  │  │
   │  │ 112% CPU · ~118 energy             │  │
   │  └────────────────────────────────────┘  │
   │  (When calm: "Everything running quietly")│
   │                                          │
   │  PORTS · 3                        All ›  │
   │  :3000  node · vite              [Quit]  │
   │  :8000  python3 · api.py         [Quit]  │
   │                                          │
   │  TOP PROCESSES                    All ›  │
   │  Spotify                    2%     410M  │
   │  Terminal                   0.4%   180M  │
   │ ──────────────────────────────────────── │
   │  Snooze · Off               Quit Vitals  │
   └──────────────────────────────────────────┘
   ```
   - Clicking **All ›** on **Ports** or **Top Processes** pushes the full searchable/sortable list view inside the same popover with a minimal `‹ Vitals` header back button; **Quit** / **Force Kill** confirmation and **Ignore** live inside both the alert card and expanded rows in the full views.
   - Tabular numerals (`.monospacedDigit()`) for all CPU, memory, energy, and port figures.
   - Typography: system SF Pro with clean uppercase tracked micro-labels (`9.5–10pt`, `+0.08em`), calm generous vertical spacing, hairline `1pt` dividers.

---

## Testing & Verification Strategy

- **Unit tests (`VitalsCoreTests`):**
  - `MetricsCalculatorTests`: baseline suppression, multi-core CPU % math, Mach timebase scaling, PID reuse reset, negative delta handling, energy score calculation.
  - `AlertEngineTests`: elapsed-duration hysteresis across simulated 2s/10s/30s cadences, minimum 2-sample guard, reset on recovery/exit, combined CPU+Energy single alert, shared per-process cooldown, global snooze, ignore rules by bundle ID and runtime `executable + argContains`, auto-clearing and manual dismissal of active alerts.
  - `ProcessControllerTests`: rejects self PID, PID 0/1, non-owned UID, and protected system names; flags `Finder` as requiring confirmation.
  - `PortScannerIntegrationTests`: binds a temporary loopback `TCP` listening socket in-process (or child helper) on port `0`, asserts `PortScanner` discovers the exact port and current PID, closes it, and asserts it disappears.
- **Manual smoke verification after bundling:**
  - Build via `./scripts/build-app.sh` and confirm `build/Vitals.app` passes `codesign --verify`.
  - Launch `Vitals.app`, verify menu bar icon + popover opens cleanly with both Resources and Ports populated.
  - Verify Vitals's own idle CPU/memory footprint stays negligible.
  - Spawn a temporary test HTTP/TCP listener (`python3 -m http.server 0`) and confirm it appears in **Ports** and exits cleanly on **Quit**.
  - Trigger a controlled CPU alert test (or temporarily lower threshold) to verify macOS notification + **Quit** / **Ignore** actions end-to-end.

---

## Left to the Builder

- Exact SF Symbol choices, typography, row padding, and color accents (supporting macOS light and dark mode).
- Exact calibration of `wakeupWeight` and `ioMBWeight` in the estimated energy formula against real macOS workloads.
- Exact notification copy and popover width/height (`~380 × 440` pt is a good starting point).
- Whether to include a `Launch at Login` toggle using `SMAppService.mainApp` in v1 (verify behavior with ad-hoc signing; defer cleanly if macOS rejects unsigned/ad-hoc login items).
- Whether clicking a port row offers a quick `Open http://localhost:<port>` action for loopback listeners (nice small touch; safe to include if trivial).

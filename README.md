<p align="center">
  <img src="docs/assets/icon.png" width="128" height="128" alt="Vitals app icon">
</p>

# Vitals

A lightweight, native macOS menu bar app for spotting runaway apps and cleaning up leftover local dev servers — without opening Activity Monitor or running `lsof`.

Built with pure Swift, SwiftUI, and native `libproc` / Mach APIs. Zero external dependencies. Zero `ps`, `top`, or `lsof` subprocess spawning.

---

## What It Does

- **Unified Nordic Dashboard** — calm glanceable overview of system CPU, memory, active alerts, local TCP listening ports, and top processes, with searchable drill-in views for **Resources**, **Ports**, and **Settings**.
- **User-owned process focus** — lists only processes owned by your user (`uid == getuid()`) so every row has full metrics and actionable controls.
- **Smart background alerts** — watches CPU, physical memory footprint, and estimated energy impact (from documented `proc_pid_rusage` counters) only. Duration-based hysteresis (`≥ 30s` continuously breached across `≥ 2` samples) and combined per-process alerts with a shared 10-minute cooldown prevent notification spam. No lingering-port alerts.
- **Scoped ignore rules** — ignores GUI apps by `bundleIdentifier`, and shared runtimes (`node`, `python3`, `ruby`, `java`, `deno`, `bun`, shells, etc.) by executable + first non-flag script/argument so ignoring one noisy script won't silence unrelated ones. Editable in Settings.
- **Safe process termination** — hard-blocks `Vitals` itself, PID `0`/`1`, non-owned UIDs, and protected system daemons. Validates process identity (`ProcessKey`: PID + start time) before signaling to guard against PID reuse. Requires explicit confirmation for `Finder` and `Force Kill` (`SIGKILL`).
- **Power-disciplined polling** — `10s` background cadence when awake, `30s` in Low Power Mode, paused on display sleep, `2s` live refresh (plus TCP port scanning) only while the popover is open.

---

## Menu Bar Status — Rising Bubbles

The monoline Nordic fish stays completely still once settled (zero idle animation CPU) and plays a smooth ~`0.36s` eased transition only when status changes:

| State | Visual | Trigger |
|---|---|---|
| **Calm** | Horizontal template fish, dot eye | Normal load, no active alerts |
| **Elevated** | Sage (`#8DC2B3` / `#2B6456`) + 1 hollow bubble | Host CPU ≥ 50%, memory ≥ 80%, or a process ≥ 70% of CPU threshold |
| **Alert** | Glacier Blue (`#7CC4FA` / `#184E77`) + 2 rising bubbles | One or more sustained CPU / memory / energy alerts |
| **Snoozed** | Dimmed template fish, closed sleeping eye | Alerts snoozed |

---

## Performance

Measured on Apple M3 (macOS 27.2, Swift 6.4.4 release `-O`, 338 user PIDs / 19 listening ports / 5,289 FDs):

| Operation | Median | p95 |
|---|---:|---:|
| `sampleProcesses()` (warm) | `0.553 ms` | `0.612 ms` |
| `sampleProcesses()` (cold) | `5.875 ms` | `6.423 ms` |
| `PortScanner.scanListeningPorts()` | `0.397 ms` | `0.458 ms` |
| `sampleHost()` | `0.002 ms` | `0.002 ms` |
| `MetricsCalculator.process()` | `0.061 ms` | `0.065 ms` |
| `AlertEngine.evaluate()` | `0.040 ms` | `0.043 ms` |

- **Estimated CPU duty cycle:** `0.0064%` at 10s awake, `0.0021%` at 30s Low Power Mode, `0.052%` at 2s popover open.
- **Measured live idle footprint:** `0.0%` CPU, ~`39 MB` physical footprint, ~`1.9 MB` release binary.

---

## Visual System

Adaptive **Fjord Slate** palette with WCAG AAA contrast for alerts:

| Token | Dark Mode | Light Mode |
|---|---|---|
| Surface | `#1A1F24` | `#F3F6F8` |
| Ink | `#E6EAED` | `#161B20` |
| CPU / Sage | `#84B9AA` | `#356E61` |
| Ports | `#8DC2B3` | `#2B6456` |
| Memory / Mist | `#96ADC2` | `#4D6A80` |
| Alert Accent | `#7CC4FA` (Glacier Blue) | `#184E77` (Baltic Navy) |

---

## Requirements

- macOS 14+ (built & tested on macOS 27.2, Apple Silicon `arm64`)
- Swift 6+ Command Line Tools (no full Xcode installation required)

---

## Build, Install & Test

```bash
# Run unit & integration tests (Swift Testing)
swift test

# Build, package, and ad-hoc sign build/Vitals.app
./scripts/build-app.sh

# Install to /Applications and launch
ditto build/Vitals.app /Applications/Vitals.app
open /Applications/Vitals.app
```

> **Note:** To start Vitals automatically at login, add `/Applications/Vitals.app` under **System Settings → General → Login Items**.

> **Note on Energy Impact:** Apple's Activity Monitor formula is private. Vitals reports an explicit **estimated energy score** calculated from documented `proc_pid_rusage` (`RUSAGE_INFO_V4`) CPU time, idle wakeups, and disk I/O counters.

---

## Architecture

```text
├── Package.swift
├── Resources/
│   └── AppIcon.icns              # Native macOS app icon (Fjord Slate + Glacier Blue fish)
├── scripts/
│   ├── build-app.sh              # Release build, Info.plist, ad-hoc codesign & verify
│   └── generate-icon.swift       # Reproducible CoreGraphics/ImageIO icon generator
├── Sources/
│   ├── VitalsCore/               # Pure Swift + libproc/Mach (no SwiftUI/AppKit)
│   │   ├── Models.swift
│   │   ├── SystemSampler.swift   # proc_listallpids, PROC_PIDTASKALLINFO, rusage_info_v4, KERN_PROCARGS2, host_statistics64
│   │   ├── PortScanner.swift     # PROC_PIDLISTFDS + PROC_PIDFDSOCKETINFO (TCP TSI_S_LISTEN)
│   │   ├── MetricsCalculator.swift
│   │   ├── AlertEngine.swift
│   │   ├── ProcessController.swift
│   │   └── SettingsStore.swift
│   └── VitalsApp/                # SwiftUI MenuBarExtra + AppKit + UserNotifications
│       ├── VitalsApp.swift
│       ├── MonitorController.swift
│       ├── NotificationService.swift
│       └── Views/
│           ├── VitalsTheme.swift
│           ├── FishMarkView.swift
│           ├── PopoverRootView.swift
│           ├── DashboardView.swift
│           ├── ResourcesView.swift
│           ├── PortsView.swift
│           └── SettingsView.swift
└── Tests/
    └── VitalsCoreTests/          # 35 Swift Testing tests across 5 suites
```

---

## Design & Plan Docs

- [Design Spec](docs/superpowers/specs/2026-12-22-vitals-design.md)
- [Implementation Plan](docs/superpowers/plans/2026-12-22-vitals.md)

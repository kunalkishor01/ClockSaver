# Technical overview

## Architecture

- ClockSaverView subclasses ScreenSaverView and renders the dashboard with AppKit.
- SysStats gathers local metrics from Darwin APIs.
- A 1440 × 900 logical canvas scales proportionally to the display.
- Drawing refreshes every 250 ms; metrics update every two seconds. CPU history is bounded to 30 readings.

| Metric | Implementation |
| --- | --- |
| CPU | host_processor_info deltas across logical cores |
| Memory | host_statistics64: active, wired and compressed pages |
| Processes | proc_listpids, proc_pidinfo, proc_name and CPU time deltas |
| Uptime | ProcessInfo.systemUptime and activeProcessorCount |
| Clock | DateFormatter and Calendar |

The first sample establishes a baseline. Process visibility depends on permissions. Individual process CPU may exceed 100% on multiple cores. RAM usage is an estimate, not Activity Monitor's exact memory metric.

## macOS validation checklist

- Build using bash build.sh and verify the bundle signature with codesign.
- Install and select ClockSaver in System Settings.
- Preview and enter full-screen mode; check clock, CPU history, memory and processes.
- Verify display scaling, normal exit behavior and bounded history after a minute.

These are intended checks, not completed test results.

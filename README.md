# ClockSaver

A native macOS screen saver by Kunal Kishor that combines a large digital clock with a bento-style system-monitoring dashboard. Written in Swift using Apple's ScreenSaver, AppKit and Darwin APIs, without third-party libraries.

![Illustrative ClockSaver dashboard](docs/dashboard-preview.png)

*Illustrative preview based on the source layout, with sample data; not a live macOS screenshot.*

## Features

- 24-hour clock, weekday, date and seconds with a progress indicator.
- Live system-wide CPU utilization and a rolling 30-sample history.
- Memory usage with a circular visualization.
- System uptime and active CPU core count.
- Top five processes by CPU utilization.
- Dark bento layout with coral accents that scales to the display.
- Dashboard redraws every 250 ms; system statistics are sampled every two seconds.

All statistics are collected locally. Process visibility depends on macOS permissions, and the memory figure is an estimate from active, wired and compressed pages.

## Technical design

ClockSaver uses a 1440 × 900 logical canvas with proportional scaling and a bounded 30-sample CPU history. Its native API implementation and planned macOS validation checks are documented in [the technical overview](docs/ARCHITECTURE.md).

## Build from source

Requires macOS with Xcode and its command-line tools installed.

```bash
git clone https://github.com/kunalkishor01/ClockSaver.git
cd ClockSaver
bash build.sh
```

You can also run the convenience launcher with `bash "Build ClockSaver.command"`.

The build script creates a locally ad-hoc-signed `ClockSaver.saver` bundle in `build/`. To install it for your user account:

```bash
mkdir -p "$HOME/Library/Screen Savers"
ditto build/ClockSaver.saver "$HOME/Library/Screen Savers/ClockSaver.saver"
```

Open System Settings, select Screen Saver, and choose ClockSaver. The exact location of screen saver settings can vary by macOS version.

The source and build instructions are provided as-is. The current build script has not yet been verified on a macOS runner. No notarized binary is provided.

## Source

- `ClockSaver.swift` – screen saver rendering, clock and system statistics.
- `Info.plist` – bundle metadata and principal view class.
- `build.sh` – local build and signing script.
- `Build ClockSaver.command` – convenience build launcher.
- `docs/ARCHITECTURE.md` – implementation and validation guide.

## License

MIT License — see [LICENSE](LICENSE). Copyright © 2026 Kunal Kishor.

## Author

Kunal Kishor · [GitHub](https://github.com/kunalkishor01)

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash build.sh
printf '\nBuild complete. To install, double-click build/ClockSaver.saver or follow the README.\n'

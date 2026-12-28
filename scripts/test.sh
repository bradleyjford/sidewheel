#!/bin/bash
# Runs the unit tests. Options are passed on to swift test.
#
# Usage:  ./scripts/test.sh [--filter SettingsTests/testGestureUsage]
set -euo pipefail
cd "$(dirname "$0")/.."
exec swift test "$@"

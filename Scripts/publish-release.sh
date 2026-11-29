#!/bin/bash
# Promote the exact candidate after native acceptance. Defaults to local checks only.
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 Scripts/publish-release.py "$@"

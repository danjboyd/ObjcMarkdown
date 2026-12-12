#!/usr/bin/env bash
# Read-only desktop diagnostics. Dan runs this during a focus lock; see README.md.
set -euo pipefail
exec python3 -I -B "$(dirname -- "${BASH_SOURCE[0]}")/capture-focus-lock.py" "$@"

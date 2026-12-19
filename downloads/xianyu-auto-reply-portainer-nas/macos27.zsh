#!/usr/bin/env zsh
set -euo pipefail
exec python3 "$(dirname "$0")/deploy.py" "$@"

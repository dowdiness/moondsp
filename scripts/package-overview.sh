#!/usr/bin/env bash
# package-overview.sh — compact package map via moon ide outline
# Run by SessionStart hook to give Claude a live view of the project.

set -euo pipefail

echo "=== moondsp package overview ==="
echo ""

for pkg in pattern scheduler browser browser/authoring browser/probes clap/engine clap/host clap/plugin cli cli/check cli/render cli/main; do
  if [ -d "$pkg" ]; then
    echo "--- $pkg ---"
    moon ide outline "$pkg" 2>/dev/null | head -30
    echo ""
  fi
done

echo "--- / (root) ---"
moon ide outline . 2>/dev/null | head -20
echo ""
echo "=== end ==="

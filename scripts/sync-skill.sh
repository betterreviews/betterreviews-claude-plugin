#!/usr/bin/env bash
# Refresh skills/betterreviews-api from the BetterReviews monorepo's origin/main.
# Usage: scripts/sync-skill.sh [path-to-monorepo]   (default: ../betterreviews)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MONOREPO="${1:-$ROOT/../betterreviews}"

git -C "$MONOREPO" fetch --quiet origin main
rm -rf "$ROOT/skills/betterreviews-api"
git -C "$MONOREPO" archive origin/main skills/betterreviews-api | tar -x -C "$ROOT"

echo "Synced skills/betterreviews-api from $(git -C "$MONOREPO" rev-parse --short origin/main)."
echo "Review the diff, bump \"version\" in .claude-plugin/plugin.json (and .cursor-plugin/plugin.json), then commit."
git -C "$ROOT" status --short skills/

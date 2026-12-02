#!/bin/bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="linuxfruitsaladai.omx-githud-lfs"
PLUGIN_DEST="$HOME/.config/omarchy/plugins/$PLUGIN_ID"

omarchy plugin validate "$SRC_DIR"

mkdir -p "$PLUGIN_DEST"
rsync -a --delete --exclude='.git' "$SRC_DIR/" "$PLUGIN_DEST/"

omarchy-shell shell rescanPlugins >/dev/null
omarchy plugin enable "$PLUGIN_ID"
omarchy bar put "$PLUGIN_ID" --section right

echo "Installed and enabled $PLUGIN_ID at $PLUGIN_DEST"

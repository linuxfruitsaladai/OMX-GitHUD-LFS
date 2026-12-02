#!/bin/bash
set -euo pipefail

PLUGIN_ID="linuxfruitsaladai.omx-githud-lfs"
PLUGIN_DEST="$HOME/.config/omarchy/plugins/$PLUGIN_ID"

omarchy plugin remove "$PLUGIN_ID" || true
rm -rf "$PLUGIN_DEST"
echo "Removed $PLUGIN_ID"

#!/usr/bin/env bash
# Installs the Godot editor binary (headless-capable) for CI / cloud dev boxes.
# Usage: tools/setup_godot.sh            -> installs to ~/.local/bin/godot
#        GODOT_VERSION=4.8 tools/setup_godot.sh
set -euo pipefail

GODOT_VERSION="${GODOT_VERSION:-4.8}"
TAG="${GODOT_VERSION}-stable"
INSTALL_DIR="${INSTALL_DIR:-$HOME/.local/bin}"
ZIP="Godot_v${TAG}_linux.x86_64.zip"
URL="https://github.com/godotengine/godot/releases/download/${TAG}/${ZIP}"

if command -v godot >/dev/null 2>&1 && godot --version 2>/dev/null | grep -q "^${GODOT_VERSION}"; then
  echo "Godot ${GODOT_VERSION} already installed: $(command -v godot)"
  exit 0
fi

mkdir -p "$INSTALL_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading ${URL}"
curl -fsSL -o "$TMP/$ZIP" "$URL"
(cd "$TMP" && unzip -q "$ZIP")
mv "$TMP/Godot_v${TAG}_linux.x86_64" "$INSTALL_DIR/godot"
chmod +x "$INSTALL_DIR/godot"

echo "Installed: $("$INSTALL_DIR/godot" --version)"
case ":$PATH:" in
  *":$INSTALL_DIR:"*) ;;
  *) echo "NOTE: add $INSTALL_DIR to your PATH" ;;
esac

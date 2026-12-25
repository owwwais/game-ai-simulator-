#!/usr/bin/env bash
# Builds the HTML5 / Web release bundle of "Happy to Help" (itch.io & GitHub Pages ready).
# Usage:
#   ./tools/build_web.sh                      # installs Web templates if missing, exports builds/web/ + itch.io zip
#   ./tools/build_web.sh --pack-only          # offline mode: exports & verifies builds/web/index.pck without templates
#   ./tools/build_web.sh --out-dir=builds/web --no-zip
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

PACK_ONLY=0
MAKE_ZIP=1
OUT_DIR="builds/web"
PRESET_NAME="Web"

for arg in "$@"; do
  case "$arg" in
    --pack-only)
      PACK_ONLY=1
      ;;
    --no-zip)
      MAKE_ZIP=0
      ;;
    --out-dir=*)
      OUT_DIR="${arg#*=}"
      ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: $0 [--pack-only] [--no-zip] [--out-dir=DIR]" >&2
      exit 2
      ;;
  esac
done

./tools/setup_godot.sh
export PATH="$HOME/.local/bin:$PATH"

GODOT_VERSION="${GODOT_VERSION:-4.8}"
TAG="${GODOT_VERSION}-stable"
RAW_VER="$(godot --version | head -n 1 | tr -d '\r')"
TEMPLATE_SUBDIR="$(echo "$RAW_VER" | cut -d. -f1-3)"
if [ -z "$TEMPLATE_SUBDIR" ]; then
  TEMPLATE_SUBDIR="${GODOT_VERSION}.stable"
fi

if [ "$(uname -s)" = "Darwin" ]; then
  TEMPLATES_BASE="$HOME/Library/Application Support/Godot/export_templates"
else
  TEMPLATES_BASE="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates"
fi
TEMPLATES_DIR="${TEMPLATES_BASE}/${TEMPLATE_SUBDIR}"

install_web_templates_if_needed() {
  if [ -f "$TEMPLATES_DIR/web_nothreads_release.zip" ] && [ -f "$TEMPLATES_DIR/web_release.zip" ]; then
    echo "Godot Web export templates already installed: $TEMPLATES_DIR"
    return 0
  fi

  local tpz="Godot_v${TAG}_export_templates.tpz"
  local url="https://github.com/godotengine/godot/releases/download/${TAG}/${tpz}"
  local tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN

  echo "Downloading Godot Web export templates from ${url} ..."
  curl -fL --retry 3 -o "$tmp/$tpz" "$url"
  mkdir -p "$TEMPLATES_DIR"
  unzip -q -o -j "$tmp/$tpz" "templates/web*" "templates/version.txt" -d "$TEMPLATES_DIR"
  echo "Installed Web export templates into $TEMPLATES_DIR"
}

ERR_PATTERN="SCRIPT ERROR|Parse Error|Failed to load script|Compile Error"
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT

echo "1/3 Importing project resources..."
timeout 45s godot --headless --import >"$LOG" 2>&1 || true
if grep -qE "$ERR_PATTERN" "$LOG"; then
  echo "❌ Import/parse errors detected before export:" >&2
  grep -E -A3 "$ERR_PATTERN" "$LOG" >&2
  exit 1
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

if [ "$PACK_ONLY" -eq 1 ]; then
  echo "2/3 Exporting Web resource pack (--pack-only) -> $OUT_DIR/index.pck ..."
  timeout 60s godot --headless --export-pack "$PRESET_NAME" "$OUT_DIR/index.pck" >"$LOG" 2>&1
else
  install_web_templates_if_needed
  echo "2/3 Exporting Web release -> $OUT_DIR/index.html ..."
  timeout 90s godot --headless --export-release "$PRESET_NAME" "$OUT_DIR/index.html" >"$LOG" 2>&1
fi

if grep -qE "$ERR_PATTERN" "$LOG"; then
  echo "❌ Script errors during Web export:" >&2
  grep -E -A3 "$ERR_PATTERN" "$LOG" >&2
  exit 1
fi

echo "3/3 Verifying exported Web artifacts..."
if [ ! -s "$OUT_DIR/index.pck" ]; then
  cat "$LOG" >&2
  echo "❌ Export failed: missing or empty $OUT_DIR/index.pck" >&2
  exit 1
fi

for required_csv in \
  "data/messages.csv" \
  "data/upgrades.csv" \
  "data/news.csv" \
  "data/chapters.csv" \
  "data/contracts.csv" \
  "data/regions.csv" \
  "data/localization/strings.csv"; do
  if ! grep -aFq "$required_csv" "$OUT_DIR/index.pck"; then
    echo "❌ Export verification failed: '$required_csv' not found inside $OUT_DIR/index.pck" >&2
    exit 1
  fi
done

if grep -aEq "res://tests/test_|res://tools/balance_sim\.gd" "$OUT_DIR/index.pck"; then
  echo "❌ Export verification failed: excluded tests/ or tools/ leaked into $OUT_DIR/index.pck" >&2
  exit 1
fi

if [ "$PACK_ONLY" -eq 0 ]; then
  for required_web_file in "index.html" "index.js" "index.wasm" "index.pck"; do
    if [ ! -s "$OUT_DIR/$required_web_file" ]; then
      cat "$LOG" >&2
      echo "❌ Export failed: missing or empty $OUT_DIR/$required_web_file" >&2
      exit 1
    fi
  done

  if [ "$MAKE_ZIP" -eq 1 ]; then
    ZIP_PATH="$(dirname "$OUT_DIR")/happy-to-help-web.zip"
    rm -f "$ZIP_PATH"
    (cd "$OUT_DIR" && zip -qr "$ROOT_DIR/$ZIP_PATH" .)
    echo "✅ Packaged itch.io Web archive: $ZIP_PATH"
  fi
fi

echo "✅ Web build verified in $OUT_DIR"

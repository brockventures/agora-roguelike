#!/bin/sh
set -eu

STAGED=0
for arg in "$@"; do
  case "$arg" in
    --staged)
      STAGED=1
      ;;
    -h|--help)
      echo "Usage: sh scripts/verify.sh [--staged]"
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $arg" >&2
      echo "Usage: sh scripts/verify.sh [--staged]" >&2
      exit 2
      ;;
  esac
done

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

GODOT_VERSION="4.7.2-stable"
GODOT_BIN_NAME="Godot_v${GODOT_VERSION}_linux.x86_64"
GODOT_ZIP_URL="https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/${GODOT_BIN_NAME}.zip"
GODOT_SHA512="9aa00f7a605200940bce3027a567b782f49bd8e940dd06ae9e987bd65aee1b1467edd56ed84fcdcbdd44354bf613bdbb4e5d2913e925850368e150c59ed54c65"
CACHE_GODOT_DIR="/cache/godot-bin"
CACHE_GODOT_BIN="${CACHE_GODOT_DIR}/${GODOT_BIN_NAME}"

bootstrap_cached_godot() {
  mkdir -p "$CACHE_GODOT_DIR"
  TMP_DIR="${CACHE_GODOT_DIR}/.tmp.$$"
  rm -rf "$TMP_DIR"
  mkdir -p "$TMP_DIR"
  if ! curl -fsSL -o "${TMP_DIR}/godot.zip" "$GODOT_ZIP_URL"; then
    rm -rf "$TMP_DIR"
    return 1
  fi
  if ! printf '%s  %s\n' "$GODOT_SHA512" "${TMP_DIR}/godot.zip" | sha512sum -c - >/dev/null 2>&1; then
    echo "ERROR: SHA512 mismatch for downloaded Godot archive." >&2
    rm -rf "$TMP_DIR"
    return 1
  fi
  if ! python3 -c "import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "${TMP_DIR}/godot.zip" "$TMP_DIR"; then
    rm -rf "$TMP_DIR"
    return 1
  fi
  if [ ! -f "${TMP_DIR}/${GODOT_BIN_NAME}" ]; then
    rm -rf "$TMP_DIR"
    return 1
  fi
  chmod +x "${TMP_DIR}/${GODOT_BIN_NAME}"
  mv -f "${TMP_DIR}/${GODOT_BIN_NAME}" "$CACHE_GODOT_BIN"
  rm -rf "$TMP_DIR"
  return 0
}

# 1. Full Godot headless test suite (never silently skip)
if [ -f /workspace/tools/modal_godot_verify.py ]; then
  echo "==> Running Godot headless suite via Modal"
  python3 /workspace/tools/modal_godot_verify.py --game-dir "$ROOT/game"
elif [ -x "$ROOT/.godot-bin/$GODOT_BIN_NAME" ]; then
  echo "==> Running Godot headless suite via local .godot-bin"
  "$ROOT/game/tests/run.sh" "$ROOT/.godot-bin/$GODOT_BIN_NAME"
elif [ -n "${GODOT:-}" ] && command -v "$GODOT" >/dev/null 2>&1; then
  echo "==> Running Godot headless suite via GODOT=$GODOT"
  "$ROOT/game/tests/run.sh" "$GODOT"
elif command -v godot >/dev/null 2>&1; then
  echo "==> Running Godot headless suite via godot in PATH"
  "$ROOT/game/tests/run.sh" "$(command -v godot)"
elif [ -x "$CACHE_GODOT_BIN" ]; then
  echo "==> Running Godot headless suite via cached Godot binary"
  "$ROOT/game/tests/run.sh" "$CACHE_GODOT_BIN"
elif [ -d /cache ] && [ -w /cache ] && command -v curl >/dev/null 2>&1 && command -v sha512sum >/dev/null 2>&1; then
  echo "==> Bootstrapping pinned Godot ${GODOT_VERSION} into ${CACHE_GODOT_DIR}"
  if ! bootstrap_cached_godot; then
    echo "ERROR: Failed to bootstrap Godot ${GODOT_VERSION} into ${CACHE_GODOT_DIR}." >&2
    exit 1
  fi
  echo "==> Running Godot headless suite via cached Godot binary"
  "$ROOT/game/tests/run.sh" "$CACHE_GODOT_BIN"
else
  echo "ERROR: No Godot test runner found." >&2
  echo "Expected /workspace/tools/modal_godot_verify.py, $ROOT/.godot-bin/$GODOT_BIN_NAME, \$GODOT, godot in PATH, or writable /cache for bootstrap." >&2
  exit 1
fi

# 2. Golden fixture drift guard
echo "==> Running golden fixture drift guard"
python3 tools/golden/check_drift.py

# 3. Fast cross-game Python test modules
echo "==> Running fast cross-game Python tests"
AGORA_SLOW_TESTS=0 python3 -m unittest \
  tests/test_deck_benchmark.py \
  tests/test_steam_store_assets.py \
  tests/test_steam_files.py \
  tests/test_export_presets.py \
  tests/test_art_harness.py \
  tests/test_golden_draw_fixtures.py \
  tests/test_golden_drift.py \
  tests/test_golden_orderbook_fixtures.py \
  tests/test_golden_settlement_fixtures.py \
  tests/test_golden_transit_hazard_fixtures.py

# 4. Full Python test discovery in full mode, or when relevant dirs changed in --staged mode
RUN_FULL_PY=0
if [ "$STAGED" -eq 0 ]; then
  RUN_FULL_PY=1
else
  CACHED_FILES=$(git diff --cached --name-only 2>/dev/null || true)
  HEAD_FILES=$(git diff --name-only HEAD 2>/dev/null || true)
  CHANGED_FILES=$(printf '%s\n%s\n' "$CACHED_FILES" "$HEAD_FILES")
  if printf '%s\n' "$CHANGED_FILES" | grep -qE '^(agora|db|tools|tests|public)/'; then
    RUN_FULL_PY=1
  fi
fi

if [ "$RUN_FULL_PY" -eq 1 ]; then
  echo "==> Running full Python unittest discovery"
  AGORA_SLOW_TESTS=0 python3 -m unittest discover -s tests
fi

echo "==> All verification checks passed."

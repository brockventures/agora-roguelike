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

# Compute changed files once in --staged mode to path-gate Godot and full Python suites
CHANGED_FILES=""
if [ "$STAGED" -eq 1 ]; then
  CACHED_FILES=$(git diff --cached --name-only 2>/dev/null || true)
  HEAD_FILES=$(git diff --name-only HEAD 2>/dev/null || true)
  UNTRACKED_FILES=$(git ls-files --others --exclude-standard 2>/dev/null || true)
  CHANGED_FILES=$(printf '%s\n%s\n%s\n' "$CACHED_FILES" "$HEAD_FILES" "$UNTRACKED_FILES" | sed '/^$/d')
fi

RUN_GODOT=0
if [ "$STAGED" -eq 0 ] || [ -z "$CHANGED_FILES" ]; then
  RUN_GODOT=1
elif printf '%s\n' "$CHANGED_FILES" | grep -qE '^(game|scripts)/|\.github/workflows/godot\.yml$'; then
  RUN_GODOT=1
fi

RUN_FULL_PY=0
if [ "$STAGED" -eq 0 ]; then
  RUN_FULL_PY=1
elif printf '%s\n' "$CHANGED_FILES" | grep -qE '^(agora|db|tools|tests|public)/'; then
  RUN_FULL_PY=1
fi

# 1. Full Godot headless test suite (never silently skip when required)
if [ "$RUN_GODOT" -eq 1 ]; then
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
else
  echo "==> Skipping Godot headless suite (--staged: no game/ or scripts/ changes)"
fi

# 2. Golden fixture drift guard
echo "==> Running golden fixture drift guard"
python3 tools/golden/check_drift.py

# 3. Fast cross-game Python test modules (skipped when Step 4 runs full discovery)
if [ "$RUN_FULL_PY" -eq 0 ]; then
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
fi

# 4. Full Python test discovery in full mode, or when relevant dirs changed in --staged mode
if [ "$RUN_FULL_PY" -eq 1 ]; then
  echo "==> Running full Python unittest discovery (parallel batches)"
  AGORA_SLOW_TESTS=0 python3 - <<'PY'
import concurrent.futures
import os
from pathlib import Path
import subprocess
import sys
import time

files = sorted(str(p) for p in Path("tests").rglob("test*.py"))
batch_size = 8
batches = [files[i : i + batch_size] for i in range(0, len(files), batch_size)]
workers = max(1, min(int(os.environ.get("AGORA_TEST_WORKERS") or (os.cpu_count() or 2)), 4))
env = os.environ.copy()

def run_batch(batch):
    t0 = time.monotonic()
    proc = subprocess.run(
        [sys.executable, "-m", "unittest", *batch],
        capture_output=True,
        text=True,
        env=env,
    )
    elapsed = time.monotonic() - t0
    return batch, proc.returncode, proc.stdout, proc.stderr, elapsed

total = len(batches)
done = 0
failed = False
with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
    futures = [ex.submit(run_batch, batch) for batch in batches]
    for fut in concurrent.futures.as_completed(futures):
        batch, rc, out, err, elapsed = fut.result()
        done += 1
        if rc == 0:
            print(f"[py {done}/{total}] OK ({len(batch)} modules, {elapsed:.1f}s)", flush=True)
        else:
            failed = True
            print(
                f"[py {done}/{total}] FAIL ({len(batch)} modules, {elapsed:.1f}s, rc={rc}): {' '.join(batch)}",
                flush=True,
            )
            if out:
                print(out, end="" if out.endswith("\n") else "\n", flush=True)
            if err:
                print(err, end="" if err.endswith("\n") else "\n", flush=True)

if failed:
    sys.exit(1)
PY
fi

echo "==> All verification checks passed."

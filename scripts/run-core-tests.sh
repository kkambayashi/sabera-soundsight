#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="$ROOT_DIR/SaberaHackathonApp/SaberaHackathonApp"
TEST_MAIN="$ROOT_DIR/Tests/AcousticCore/main.swift"

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/acoustic-core-tests.XXXXXX")"
trap 'rm -rf "$TMP_WORK"' EXIT

BIN_PATH="$TMP_WORK/acoustic-core-tests"
MOD_CACHE="$TMP_WORK/swift-module-cache"
mkdir -p "$MOD_CACHE"

echo "Building AcousticCore tests..."
swiftc \
  -module-cache-path "$MOD_CACHE" \
  -o "$BIN_PATH" \
  "$APP_SRC"/Models/*.swift \
  "$APP_SRC"/DSP/*.swift \
  "$APP_SRC"/Matcher/*.swift \
  "$APP_SRC"/State/*.swift \
  "$TEST_MAIN"

echo "Running AcousticCore tests..."
"$BIN_PATH"

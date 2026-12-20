#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# Build script for blaise-updater (Blaise Compiler GUI Bootstrapper & Updater)

find_ftml_embed() {
  if command -v ftml_embed >/dev/null 2>&1; then
    command -v ftml_embed
  elif [ -x "${HOME}/.local/bin/ftml_embed" ]; then
    echo "${HOME}/.local/bin/ftml_embed"
  elif [ -x "../florialib/bin/ftml_embed" ]; then
    echo "../florialib/bin/ftml_embed"
  else
    echo "==> ftml_embed not found, building from florialib..." >&2
    (cd ../florialib && ./build.sh install >/dev/null 2>&1)
    echo "${HOME}/.local/bin/ftml_embed"
  fi
}

find_blaise() {
  local bin
  bin="$(command -v blaise 2>/dev/null || true)"
  if [ -z "${bin}" ] || [ ! -x "${bin}" ]; then
    if [ -x "${HOME}/.local/bin/blaise" ]; then
      bin="${HOME}/.local/bin/blaise"
    elif [ -x "${HOME}/blaise/files/releases/v0.17.0-pre/blaise" ]; then
      bin="${HOME}/blaise/files/releases/v0.17.0-pre/blaise"
    fi
  fi
  echo "${bin}"
}

ftml_sources() {
  find src/main/ftml -type f \( -name '*.ftml' -o -name '*.js' -o -name '*.mjs' \) | sort
}

RES_PAS="src/main/pascal/blaiseupdater.res.pas"

embed_ftml_bundle() {
  local FTML_EMBED
  FTML_EMBED="$(find_ftml_embed)"
  mapfile -t ftml_inputs < <(ftml_sources)
  "${FTML_EMBED}" \
    --base-dir src/main/ftml \
    --out "${RES_PAS}" \
    --unit BlaiseUpdater.Res \
    "${ftml_inputs[@]}"
  touch src/main/pascal/blaiseupdater.window.pas 2>/dev/null || true
  rm -rf target/units target/test-units 2>/dev/null || true
}

ensure_ftml() {
  if [ ! -f "${RES_PAS}" ] || \
     [ -n "$(find src/main/ftml -type f \( -name '*.ftml' -o -name '*.js' -o -name '*.mjs' \) -newer "${RES_PAS}")" ]; then
    echo "==> Regenerating FTML resource unit using ftml_embed..."
    embed_ftml_bundle
  fi
}

BLAISE_BIN="$(find_blaise)"
if [ -z "${BLAISE_BIN}" ]; then
  echo "Error: Blaise compiler binary not found in PATH or ~/.local/bin/blaise" >&2
  exit 1
fi

if [ -z "${BLAISE_RTL_SRC:-}" ] && [ -d "${HOME}/blaise/files/compiler/src/main/pascal" ]; then
  export BLAISE_RTL_SRC="${HOME}/blaise/files/compiler/src/main/pascal"
fi

export LIBRARY_PATH="/home/afumi/.local/usr/lib/x86_64-linux-gnu${LIBRARY_PATH:+:$LIBRARY_PATH}"

TARGET="${1:-blaise}"

case "${TARGET}" in
  test)
    echo "==> Running tests with Blaise Compiler (${BLAISE_BIN})..."
    shift 1 || true
    ensure_ftml
    pasbuild test --compiler "${BLAISE_BIN}" "$@"
    ;;
  clean)
    echo "==> Cleaning target artifacts..."
    shift 1 || true
    rm -f "${RES_PAS}" src/main/pascal/blaiseupdater.res
    pasbuild clean "$@"
    ;;
  ftml)
    echo "==> Embedding FTML unit using ftml_embed..."
    embed_ftml_bundle
    ;;
  run)
    shift 1 || true
    ensure_ftml
    pasbuild compile --compiler "${BLAISE_BIN}"
    exec ./target/blaise-updater "$@"
    ;;
  windows)
    echo "==> Cross-compiling blaise-updater.exe (windows-x86_64)..."
    shift 1 || true
    ensure_ftml
    mkdir -p target/windows ../florialib/target/windows/units
    "${BLAISE_BIN}" --target windows-x86_64 \
      --source src/main/pascal/blaise-updater.pas \
      --unit-cache ../florialib/target/windows/units \
      --unit-path ../florialib/core/src/main/pascal \
      --unit-path ../florialib/path/src/main/pascal \
      --unit-path ../florialib/image/src/main/pascal \
      --unit-path ../florialib/dom/src/main/pascal \
      --unit-path ../florialib/text/src/main/pascal \
      --unit-path ../florialib/canvas/src/main/pascal \
      --unit-path ../florialib/svg/src/main/pascal \
      --unit-path ../florialib/gpu/src/main/pascal \
      --unit-path ../florialib/x11/src/main/pascal \
      --unit-path ../florialib/win32/src/main/pascal \
      --unit-path ../florialib/toolkit/src/main/pascal \
      --unit-path ../florialib/ftml/src/main/pascal \
      --unit-path ../floriajs/src/main/pascal \
      --unit-path src/main/pascal \
      --output target/blaise-updater.exe "$@"
    ;;
  wine-test)
    echo "==> Cross-compiling and running blaise-updater tests under Wine..."
    shift 1 || true
    ensure_ftml
    mkdir -p target/windows ../florialib/target/windows/units
    "${BLAISE_BIN}" --target windows-x86_64 \
      --source src/test/pascal/TestRunner.pas \
      --unit-cache ../florialib/target/windows/units \
      --unit-path ../florialib/core/src/main/pascal \
      --unit-path ../florialib/path/src/main/pascal \
      --unit-path ../florialib/image/src/main/pascal \
      --unit-path ../florialib/dom/src/main/pascal \
      --unit-path ../florialib/text/src/main/pascal \
      --unit-path ../florialib/canvas/src/main/pascal \
      --unit-path ../florialib/svg/src/main/pascal \
      --unit-path ../florialib/gpu/src/main/pascal \
      --unit-path ../florialib/x11/src/main/pascal \
      --unit-path ../florialib/win32/src/main/pascal \
      --unit-path ../florialib/toolkit/src/main/pascal \
      --unit-path ../florialib/ftml/src/main/pascal \
      --unit-path ../floriajs/src/main/pascal \
      --unit-path src/main/pascal \
      --unit-path src/test/pascal \
      --output target/windows/TestRunner.exe
    WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}" WINEDEBUG="${WINEDEBUG:--all}" \
      wine target/windows/TestRunner.exe "$@"
    ;;
  wine)
    shift 1 || true
    "$0" windows
    WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}" WINEDEBUG="${WINEDEBUG:--all}" \
      exec wine target/blaise-updater.exe "$@"
    ;;
  fpc)
    echo "Error: the Free Pascal Compiler target is no longer supported; use ./build.sh blaise." >&2
    exit 1
    ;;
  blaise|compile|*)
    echo "==> Compiling blaise-updater with Blaise Compiler (${BLAISE_BIN})..."
    if [ "${TARGET}" = "blaise" ] || [ "${TARGET}" = "compile" ]; then
      shift 1 || true
    fi
    ensure_ftml
    pasbuild compile --compiler "${BLAISE_BIN}" "$@"
    ;;
esac

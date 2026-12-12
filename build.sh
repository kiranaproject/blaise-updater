#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# Build script for blaise-updater (Blaise Compiler GUI Bootstrapper & Updater)

find_ftml_embed() {
  if command -v ftml_embed >/dev/null 2>&1; then
    command -v ftml_embed
  elif [ -x "${HOME}/.local/bin/ftml_embed" ]; then
    echo "${HOME}/.local/bin/ftml_embed"
  else
    echo "==> ftml_embed not found, building from florialib..." >&2
    (cd ../florialib && ./build.sh install >/dev/null 2>&1)
    echo "${HOME}/.local/bin/ftml_embed"
  fi
}

ftml_sources() {
  find src/main/ftml -type f \( -name '*.ftml' -o -name '*.js' -o -name '*.mjs' \) | sort
}

embed_ftml_bundle() {
  local FTML_EMBED
  FTML_EMBED="$(find_ftml_embed)"
  mapfile -t ftml_inputs < <(ftml_sources)
  "${FTML_EMBED}" \
    --base-dir src/main/ftml \
    --res src/main/pascal/blaiseupdater.res \
    "${ftml_inputs[@]}"
  touch src/main/pascal/blaiseupdater.window.pas 2>/dev/null || true
  rm -rf target/units target/test-units 2>/dev/null || true
}

ensure_ftml() {
  if [ ! -f src/main/pascal/blaiseupdater.res ] || \
     [ -n "$(find src/main/ftml -type f \( -name '*.ftml' -o -name '*.js' -o -name '*.mjs' \) -newer src/main/pascal/blaiseupdater.res)" ]; then
    echo "==> Regenerating FTML resource (.res) using ftml_embed..."
    embed_ftml_bundle
  fi
}

TARGET="${1:-compile}"

case "${TARGET}" in
  test)
    echo "==> Running tests with pasbuild..."
    shift 1 || true
    ensure_ftml
    pasbuild test "$@"
    ;;
  clean)
    echo "==> Cleaning target artifacts..."
    shift 1 || true
    rm -f src/main/pascal/blaiseupdater.res
    pasbuild clean "$@"
    ;;
  ftml)
    echo "==> Embedding FTML (.res) using ftml_embed..."
    embed_ftml_bundle
    ;;
  run)
    ensure_ftml
    pasbuild compile
    exec ./target/blaise-updater "$@"
    ;;
  compile|fpc|*)
    echo "==> Compiling blaise-updater with pasbuild..."
    if [ "${TARGET}" = "compile" ] || [ "${TARGET}" = "fpc" ]; then
      shift 1 || true
    fi
    ensure_ftml
    pasbuild compile "$@"
    ;;
esac

#!/usr/bin/env bash
# Launch FilmCraft for Linux. Uses an updated official build from .runtime/ when present,
# otherwise the locally built release binary. Pass --cli to run filmcraft-cli instead.
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

use_cli=0
if [[ "${1:-}" == "--cli" ]]; then
  use_cli=1
  shift
fi

detect_arch() {
  case "$(uname -m)" in
    aarch64 | arm64) echo aarch64 ;;
    x86_64 | amd64) echo x86_64 ;;
    riscv64) echo riscv64 ;;
    *) die "unsupported CPU architecture: $(uname -m)" ;;
  esac
}

if [[ "$use_cli" = 1 ]]; then
  candidates=(
    "$ROOT/.runtime/bin/filmcraft-cli"
    "$ROOT/target/release/filmcraft-cli"
    "$ROOT/target/debug/filmcraft-cli"
  )
else
  candidates=(
    "$ROOT/.runtime/bin/filmcraft"
    "$ROOT/target/release/filmcraft"
    "$ROOT/target/debug/filmcraft"
  )
fi

bin=""
for c in "${candidates[@]}"; do
  if [[ -x "$c" ]]; then
    bin="$c"
    break
  fi
done

if [[ -z "$bin" ]]; then
  die "FilmCraft is not built yet. Run ./setup.sh first, or ./update.sh to fetch an official release."
fi

# A locally built binary may need the bundled fonts dir for Japanese/Chinese/Arabic fallbacks;
# the build already embeds them when CRAFT_FONTS_DIR was set, so nothing else to export here.
export FILMCRAFT_ARCH="$(detect_arch)"
exec "$bin" "$@"

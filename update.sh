#!/usr/bin/env bash
# Update FilmCraft to the latest official release for the detected CPU architecture.
# Downloads the signed-upstream release tarball, verifies it against SHA256SUMS.txt and
# installs it under .runtime/, which start.sh prefers over a local build.
#
# Usage: ./update.sh [--rebuild] [--force]
#   --rebuild   also update Rust, craft-fonts and Cargo dependencies and rebuild from source
#   --force     reinstall even if the installed version is already up to date
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$ROOT"

log() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}
need curl
need tar
need sha256sum

detect_arch() {
  case "$(uname -m)" in
    aarch64 | arm64) echo aarch64 ;;
    x86_64 | amd64) echo x86_64 ;;
    riscv64) echo riscv64 ;;
    *) die "unsupported CPU architecture: $(uname -m) (supported: aarch64, x86_64, riscv64)" ;;
  esac
}

REBUILD=0
FORCE=0
for arg in "$@"; do
  case "$arg" in
    --rebuild) REBUILD=1 ;;
    --force) FORCE=1 ;;
    --help | -h)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *) die "unknown argument: $arg" ;;
  esac
done

ARCH="$(detect_arch)"
REPO="storytold/filmcraft"
API="https://api.github.com/repos/$REPO/releases/latest"
RUNTIME="$ROOT/.runtime"
VERSION_FILE="$RUNTIME/VERSION"

current_version() {
  if [[ -f "$VERSION_FILE" ]]; then
    tr -d '[:space:]' <"$VERSION_FILE"
  elif [[ -f "$ROOT/.setup-version" ]]; then
    tr -d '[:space:]' <"$ROOT/.setup-version"
  else
    echo "0.0.0"
  fi
}

version_gt() {
  # true when $1 > $2 using version sort
  [[ "$1" != "$2" ]] && [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]
}

log "Detecting latest FilmCraft release from GitHub ($REPO)"
latest_json="$(curl -fsSL --max-time 30 "$API")" || die "could not reach GitHub releases API"
tag="$(printf '%s' "$latest_json" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])' 2>/dev/null || true)"
[[ -n "$tag" ]] || die "could not parse latest release tag"
latest="${tag#v}"
current="$(current_version)"
log "Installed: $current  Latest: $latest (Linux $ARCH)"

if [[ "$FORCE" = 0 ]] && ! version_gt "$latest" "$current"; then
  log "FilmCraft is already up to date"
else
  asset="filmcraft-${latest}-linux-${ARCH}.tar.gz"
  base="https://github.com/$REPO/releases/download/${tag}"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/filmcraft-update.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  log "Downloading $asset"
  curl -fsSL --retry 3 --max-time 600 -o "$tmp/$asset" "$base/$asset" || die "download failed: $base/$asset"
  log "Verifying checksum"
  curl -fsSL --retry 3 --max-time 60 -o "$tmp/SHA256SUMS.txt" "$base/SHA256SUMS.txt" || die "could not download SHA256SUMS.txt"
  expected="$(awk -v f="$asset" '$2 == f || $2 == ("*" f) {print $1; exit}' "$tmp/SHA256SUMS.txt")"
  [[ -n "$expected" ]] || die "no checksum for $asset in SHA256SUMS.txt"
  actual="$(sha256sum "$tmp/$asset" | awk '{print $1}')"
  if [[ "$expected" != "$actual" ]]; then
    die "checksum mismatch for $asset: expected $expected, got $actual"
  fi
  log "Extracting"
  tar -xzf "$tmp/$asset" -C "$tmp"
  src="$tmp/filmcraft-${latest}-linux-${ARCH}"
  [[ -d "$src" ]] || src="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d -name "filmcraft-*" | head -n1)"
  [[ -d "$src" && -x "$src/install.sh" ]] || die "release archive did not contain install.sh"
  log "Installing into $RUNTIME"
  mkdir -p "$RUNTIME"
  "$src/install.sh" --prefix "$RUNTIME"
  printf '%s\n' "$latest" >"$VERSION_FILE"
  log "Updated FilmCraft to $latest"
fi

if [[ "$REBUILD" = 1 ]]; then
  log "Rebuilding from source (Rust deps + craft-fonts + local build)"
  export PATH="$HOME/.cargo/bin:$PATH"
  if command -v rustup >/dev/null 2>&1; then
    rustup update stable || warn "rustup update failed; keeping current toolchain"
  fi
  if [[ -d "$ROOT/.deps/craft-fonts/.git" ]]; then
    git -C "$ROOT/.deps/craft-fonts" pull --ff-only --depth 1 || warn "craft-fonts update failed"
  fi
  cargo update --locked >/dev/null 2>&1 || true
  if [[ -x "$ROOT/setup.sh" ]]; then
    "$ROOT/setup.sh" --no-deps
  else
    die "setup.sh not found; cannot rebuild"
  fi
fi

log "Done. Start with ./start.sh"

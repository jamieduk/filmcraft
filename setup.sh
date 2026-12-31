#!/usr/bin/env bash
# FilmCraft local setup for Linux (detects CPU architecture).
# Installs system dependencies, Rust, fetches online build inputs (craft-fonts, Cargo deps)
# and builds the desktop app plus CLI.
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$ROOT"

log() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

detect_arch() {
  case "$(uname -m)" in
    aarch64 | arm64) echo aarch64 ;;
    x86_64 | amd64) echo x86_64 ;;
    riscv64) echo riscv64 ;;
    *) die "unsupported CPU architecture: $(uname -m) (supported: aarch64, x86_64, riscv64)" ;;
  esac
}

ARCH="$(detect_arch)"
log "Detected architecture: $ARCH ($(uname -s) $(uname -r))"

NO_DEPS=0
SKIP_FONTS=0
JOBS="${CARGO_BUILD_JOBS:-}"
for arg in "$@"; do
  case "$arg" in
    --no-deps) NO_DEPS=1 ;;
    --skip-fonts) SKIP_FONTS=1 ;;
    --help | -h)
      sed -n '2,5p' "$0"
      echo "Options: --no-deps  --skip-fonts  --help"
      exit 0
      ;;
    *) die "unknown argument: $arg" ;;
  esac
done

# ---- system dependencies -------------------------------------------------------------------------
APT_PACKAGES=(
  build-essential pkg-config curl git ca-certificates
  libasound2-dev libgtk-3-dev libssl-dev libdbus-1-dev
  libx11-dev libxkbcommon-dev libwayland-dev
  libxcb1-dev libxcb-render0-dev
  libxrandr-dev libxi-dev libxcursor-dev
)
OPTIONAL_PACKAGES=(libxkbcommon-x11-dev libxcb-shape0-dev libxcb-xfixes0-dev ffmpeg libvulkan1)

if [[ "$NO_DEPS" = 0 ]]; then
  if command -v apt-get >/dev/null 2>&1; then
    missing=()
    for pkg in "${APT_PACKAGES[@]}"; do
      if ! dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -q 'install ok installed'; then
        missing+=("$pkg")
      fi
    done
    optional_missing=()
    for pkg in "${OPTIONAL_PACKAGES[@]}"; do
      if ! dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -q 'install ok installed'; then
        optional_missing+=("$pkg")
      fi
    done
    if [[ ${#missing[@]} -gt 0 || ${#optional_missing[@]} -gt 0 ]]; then
      to_install=("${missing[@]}" "${optional_missing[@]}")
      log "Installing apt packages: ${to_install[*]}"
      apt_cmd=(apt-get install -y "${to_install[@]}")
      if [[ "$(id -u)" = 0 ]]; then
        DEBIAN_FRONTEND=noninteractive apt-get update
        DEBIAN_FRONTEND=noninteractive "${apt_cmd[@]}"
      elif command -v sudo >/dev/null 2>&1; then
        if sudo -n true 2>/dev/null; then
          sudo DEBIAN_FRONTEND=noninteractive apt-get update
          sudo DEBIAN_FRONTEND=noninteractive "${apt_cmd[@]}"
        else
          # Optional packages are not required for the build; only demand the required ones.
          if [[ ${#missing[@]} -gt 0 ]]; then
            log "Administrator rights are needed to install: ${missing[*]}"
            sudo DEBIAN_FRONTEND=noninteractive apt-get update
            sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}"
            if [[ ${#optional_missing[@]} -gt 0 ]]; then
              sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${optional_missing[@]}" || warn "optional packages failed: ${optional_missing[*]}"
            fi
          else
            log "Only optional packages are missing (${optional_missing[*]}); continuing without them"
          fi
        fi
      else
        if [[ ${#missing[@]} -gt 0 ]]; then
          die "missing packages (${missing[*]}) and neither root nor sudo is available; install them and re-run"
        fi
        warn "optional packages missing: ${optional_missing[*]}"
      fi
    else
      log "All system dependencies are already installed"
    fi
  else
    log "apt-get not found; assuming system dependencies are installed"
  fi
fi

# ---- Rust toolchain ------------------------------------------------------------------------------
export PATH="$HOME/.cargo/bin:$PATH"
need_rust=0
if ! command -v cargo >/dev/null 2>&1; then
  need_rust=1
else
  rust_ver="$(rustc --version | awk '{print $2}')"
  # true when rust_ver < 1.95 (min required by Cargo.toml)
  if [[ "$rust_ver" != "1.95" && "$(printf '%s\n1.95\n' "$rust_ver" 1.95 | sort -V | head -n1)" != "1.95" ]]; then
    need_rust=1
  fi
fi
if [[ "$need_rust" = 1 ]]; then
  log "Installing Rust (stable) via rustup"
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable --profile minimal
  export PATH="$HOME/.cargo/bin:$PATH"
fi
command -v cargo >/dev/null 2>&1 || die "cargo is still not available after install"
if command -v rustup >/dev/null 2>&1; then
  log "Ensuring rustfmt/clippy and updating stable toolchain"
  rustup component add rustfmt clippy >/dev/null 2>&1 || true
fi
log "Using $(rustc --version), $(cargo --version)"

# ---- online build inputs -------------------------------------------------------------------------
DEPS_DIR="$ROOT/.deps"
mkdir -p "$DEPS_DIR"
FONTS_DIR="$DEPS_DIR/craft-fonts"
export CRAFT_FONTS_DIR="$FONTS_DIR"
if [[ "$SKIP_FONTS" = 0 ]]; then
  if [[ ! -d "$FONTS_DIR/.git" ]]; then
    if [[ -d "$FONTS_DIR" && -f "$FONTS_DIR/fonts/manifest.txt" ]]; then
      log "Using existing $FONTS_DIR"
    else
      log "Fetching craft-fonts (https://github.com/storytold/craft-fonts)"
      rm -rf "$FONTS_DIR"
      if ! git clone --depth 1 https://github.com/storytold/craft-fonts.git "$FONTS_DIR"; then
        warn "could not clone craft-fonts; building without Japanese/Chinese/Arabic fallback fonts"
        unset CRAFT_FONTS_DIR
      fi
    fi
  else
    log "Updating craft-fonts"
    git -C "$FONTS_DIR" pull --ff-only --depth 1 || warn "craft-fonts update failed; using existing checkout"
  fi
  if [[ -n "${CRAFT_FONTS_DIR:-}" && ! -f "$FONTS_DIR/fonts/manifest.txt" ]]; then
    warn "craft-fonts checkout has no fonts/manifest.txt; building without it"
    unset CRAFT_FONTS_DIR
  fi
else
  unset CRAFT_FONTS_DIR
fi

# Cargo fetches pinned git dependencies (craft-libs, egui/winit forks) from the network.
log "Fetching Cargo dependencies (including pinned git repos)"
cargo fetch --locked

# ---- build ---------------------------------------------------------------------------------------
if [[ -z "$JOBS" ]]; then
  cpus="$(nproc 2>/dev/null || echo 2)"
  mem_mb="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 4096)"
  if [[ "$mem_mb" -lt 6144 ]]; then
    JOBS=1
    # Thin LTO linking can exhaust low-memory boards; keep optimization but skip LTO there.
    export CARGO_PROFILE_RELEASE_LTO="${CARGO_PROFILE_RELEASE_LTO:-false}"
    log "Low memory detected (${mem_mb} MiB); building with 1 job and LTO disabled"
  else
    JOBS=$((cpus > 2 ? 2 : cpus))
  fi
fi
export CARGO_BUILD_JOBS="$JOBS"

export FILMCRAFT_BUILD_DATE="${FILMCRAFT_BUILD_DATE:-$(date -u +%Y-%m-%d)}"
if [[ -z "${FILMCRAFT_BUILD_SHA:-}" ]]; then
  FILMCRAFT_BUILD_SHA="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
  export FILMCRAFT_BUILD_SHA
fi

log "Building FilmCraft (release; $CARGO_BUILD_JOBS job(s))"
if [[ -n "${CRAFT_FONTS_DIR:-}" ]]; then
  log "Embedding fonts from $CRAFT_FONTS_DIR"
fi
cargo build --release --locked -p filmcraft -p filmcraft-cli

BIN="$ROOT/target/release/filmcraft"
CLI="$ROOT/target/release/filmcraft-cli"
[[ -x "$BIN" ]] || die "build finished but $BIN is missing"
[[ -x "$CLI" ]] || die "build finished but $CLI is missing"
printf '%s\n' "$(awk '
  /^\[/ { in_pkg = ($0 == "[workspace.package]") ; next }
  in_pkg && $1 == "version" { gsub(/[\" ]/, "", $3); print $3; exit }
' "$ROOT/Cargo.toml")" >"$ROOT/.setup-version"

log "Setup complete. Launch with ./start.sh"
log "  GUI: $BIN"
log "  CLI: $CLI"

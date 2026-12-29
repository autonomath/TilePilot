#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

ARCH="$(uname -m)"
OUTPUT_DIR="$ROOT_DIR/dist/bundled-helpers/$ARCH/Helpers"
CACHE_DIR="$ROOT_DIR/dist/bundled-helpers-cache"

YABAI_VERSION="7.1.25"
YABAI_SOURCE_REVISION="02de172f8706c3e2eaa679478897d7346e82b564"
YABAI_SOURCE_URL="https://codeload.github.com/asmvik/yabai/tar.gz/refs/tags/v7.1.25"
YABAI_SOURCE_SHA256="f60f503b24896dcb4babc034b2f85494e4be2cab6e0d41575a2f03e767403602"
# Without it, yabai takes up to a minute to start: it searches for windows that apps closed but kept.
YABAI_PATCH="$ROOT_DIR/scripts/patches/yabai-skip-closed-windows.patch"

# skhd.zig, which TilePilot runs only for shortcuts it can't listen for. Its program is called skhd.
SKHD_ZIG_VERSION="0.2.4"
SKHD_ZIG_SOURCE_REVISION="9b609b14f67a453abe171dd3274d9e3b9b701848"
SKHD_ZIG_SOURCE_URL="https://codeload.github.com/jackielii/skhd.zig/tar.gz/refs/tags/v0.2.4"
SKHD_ZIG_SOURCE_SHA256="7402960ee98be5727294e6e64c1aa18caf0d6dbeafe769d1c6da517f37e5f93b"

# The compiler skhd.zig asks for. It is only used here and never installed.
ZIG_VERSION="0.17.0"
case "$ARCH" in
  arm64)
    ZIG_PLATFORM="aarch64-macos"
    ZIG_SHA256="b607e9b9234790a008116ae5bdb71c6243b84b9fb42a53a9e70fde41c06c536a"
    ;;
  *)
    ZIG_PLATFORM="x86_64-macos"
    ZIG_SHA256="4f9a1c5269aa17ebda5e6d3c2b89d6cbf36f7d2b22a0306e9ab98f25f95529c6"
    ;;
esac
ZIG_URL="https://ziglang.org/download/$ZIG_VERSION/zig-$ZIG_PLATFORM-$ZIG_VERSION.tar.xz"

usage() {
  cat <<EOF
Usage: scripts/prepare_bundled_helpers.sh [--output-dir <dir>]

Fetches and prepares the pinned yabai and skhd.zig helper binaries for the
current machine architecture, then writes:
  yabai
  yabai-LICENSE.txt
  skhd
  skhd.zig-LICENSE.txt
  helper-manifest.json

Default output:
  $OUTPUT_DIR
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-dir)
      shift
      OUTPUT_DIR="${1:-}"
      if [[ -z "$OUTPUT_DIR" ]]; then
        echo "--output-dir requires a value" >&2
        exit 1
      fi
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

require_tool() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "Missing required tool: $1" >&2
    exit 1
  }
}

require_tool curl
require_tool tar
require_tool shasum
require_tool xcrun
require_tool make
require_tool patch

mkdir -p "$OUTPUT_DIR" "$CACHE_DIR"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tilepilot-helpers.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

download_if_needed() {
  local url="$1"
  local destination="$2"
  if [[ ! -f "$destination" ]]; then
    # A download that breaks off must not pass for the file next time.
    curl -L --fail --silent --show-error "$url" -o "$destination.part"
    mv "$destination.part" "$destination"
  fi
}

verify_sha256() {
  local file="$1"
  local expected="$2"
  local actual
  actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  if [[ "$actual" != "$expected" ]]; then
    echo "SHA256 mismatch for $file" >&2
    echo "expected: $expected" >&2
    echo "actual:   $actual" >&2
    exit 1
  fi
}

build_yabai() {
  # The name holds everything that decides the result, so a new version or patch builds again.
  local patch_checksum
  patch_checksum="$(binary_sha256 "$YABAI_PATCH")"
  local built="$CACHE_DIR/yabai-$YABAI_VERSION-${YABAI_SOURCE_SHA256:0:12}-${patch_checksum:0:12}"
  if [[ ! -x "$built/yabai" ]]; then
    local archive="$CACHE_DIR/yabai-$YABAI_VERSION-source.tar.gz"
    download_if_needed "$YABAI_SOURCE_URL" "$archive"
    verify_sha256 "$archive" "$YABAI_SOURCE_SHA256"

    local source_dir="$WORK_DIR/yabai"
    mkdir -p "$source_dir"
    tar -xzf "$archive" -C "$source_dir" --strip-components 1
    patch --batch --fuzz=0 -p1 -d "$source_dir" < "$YABAI_PATCH" >&2
    make -C "$source_dir" install >&2
    [[ "$("$source_dir/bin/yabai" --version)" == "yabai-v$YABAI_VERSION" ]] || {
      echo "The yabai that was built isn't version $YABAI_VERSION." >&2
      exit 1
    }
    mkdir -p "$built"
    install -m 644 "$source_dir/LICENSE.txt" "$built/yabai-LICENSE.txt"
    install -m 755 "$source_dir/bin/yabai" "$built/yabai"
  fi
  install -m 755 "$built/yabai" "$OUTPUT_DIR/yabai"
  install -m 644 "$built/yabai-LICENSE.txt" "$OUTPUT_DIR/yabai-LICENSE.txt"
}

build_skhd_zig() {
  # The name holds everything that decides the result, so a new version builds again.
  local built="$CACHE_DIR/skhd.zig-$SKHD_ZIG_VERSION-$ARCH-macos13-${SKHD_ZIG_SOURCE_SHA256:0:12}-zig$ZIG_VERSION"
  if [[ ! -x "$built/skhd" ]]; then
    local archive="$CACHE_DIR/skhd.zig-$SKHD_ZIG_VERSION.tar.gz"
    download_if_needed "$SKHD_ZIG_SOURCE_URL" "$archive"
    verify_sha256 "$archive" "$SKHD_ZIG_SOURCE_SHA256"
    local compiler="$CACHE_DIR/zig-$ZIG_PLATFORM-$ZIG_VERSION.tar.xz"
    download_if_needed "$ZIG_URL" "$compiler"
    verify_sha256 "$compiler" "$ZIG_SHA256"

    local source_dir="$WORK_DIR/skhd.zig"
    mkdir -p "$source_dir" "$WORK_DIR/zig"
    tar -xzf "$archive" -C "$source_dir" --strip-components 1
    tar -xJf "$compiler" -C "$WORK_DIR/zig" --strip-components 1
    # Its build file checks what it downloads by hash. Left to itself, it builds for this Mac's own
    # chip, which older ones may not run.
    (
      cd "$source_dir"
      ZIG_GLOBAL_CACHE_DIR="$WORK_DIR/zig-global" ZIG_LOCAL_CACHE_DIR="$WORK_DIR/zig-local" \
        "$WORK_DIR/zig/zig" build -Doptimize=ReleaseFast -Dtarget="$ZIG_PLATFORM.13.0" -Dcpu=baseline
    ) >&2
    [[ -f "$source_dir/zig-out/bin/skhd" ]] || {
      echo "Built skhd.zig binary not found." >&2
      exit 1
    }
    local oldest_macos
    oldest_macos="$(xcrun vtool -show-build "$source_dir/zig-out/bin/skhd" | awk '$1 == "minos" {print $2}')"
    [[ "$oldest_macos" == "13.0" ]] || {
      echo "skhd.zig was built for macOS $oldest_macos and later, not 13.0." >&2
      exit 1
    }
    mkdir -p "$built"
    install -m 644 "$source_dir/LICENSE" "$built/skhd.zig-LICENSE.txt"
    install -m 755 "$source_dir/zig-out/bin/skhd" "$built/skhd"
  fi
  install -m 755 "$built/skhd" "$OUTPUT_DIR/skhd"
  install -m 644 "$built/skhd.zig-LICENSE.txt" "$OUTPUT_DIR/skhd.zig-LICENSE.txt"
}

binary_sha256() {
  shasum -a 256 "$1" | awk '{print $1}'
}

write_manifest() {
  local generated_at
  generated_at="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  local yabai_checksum
  local skhd_zig_checksum
  yabai_checksum="$(binary_sha256 "$OUTPUT_DIR/yabai")"
  skhd_zig_checksum="$(binary_sha256 "$OUTPUT_DIR/skhd")"

  cat > "$OUTPUT_DIR/helper-manifest.json" <<EOF
{
  "generatedAt": "$generated_at",
  "helpers": [
    {
      "helper": "yabai",
      "version": "$YABAI_VERSION",
      "architecture": "$ARCH",
      "sourceURL": "$YABAI_SOURCE_URL",
      "sourceRevision": "$YABAI_SOURCE_REVISION",
      "checksumSHA256": "$yabai_checksum"
    },
    {
      "helper": "skhd",
      "version": "$SKHD_ZIG_VERSION",
      "architecture": "$ARCH",
      "sourceURL": "$SKHD_ZIG_SOURCE_URL",
      "sourceRevision": "$SKHD_ZIG_SOURCE_REVISION",
      "checksumSHA256": "$skhd_zig_checksum"
    }
  ]
}
EOF
}

build_yabai
build_skhd_zig
write_manifest

echo "$OUTPUT_DIR"

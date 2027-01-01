#!/usr/bin/env bash
# Install the pinned Blood 0.0.30 compiler and std-store from anomalyco/blood GitHub Releases
# into .toolchain/blood-0.0.30, then fetch locked dependencies via `blood pkg fetch`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VER="0.0.30"
TAG="v${VER}"
REPO="${BLOODSHOT_TOOLCHAIN_REPO:-anomalyco/blood}"
DEST="$ROOT/.toolchain/blood-${VER}"

FETCH_PKG=1
case "$*" in
  "") ;;
  --no-fetch) FETCH_PKG=0 ;;
  -h|--help)
    echo "usage: $0 [--no-fetch]"
    echo "Install the pinned Blood $VER compiler and fetch package.lock dependencies."
    exit 0
    ;;
  *) echo "usage: $0 [--no-fetch]" >&2; exit 2 ;;
esac

case "$(uname -sm)" in
  "Darwin arm64")
    HOST=macos-arm64
    EXPECTED_SHA256="302e8fa1c7cdf15822870f8c4577eb7fd1f4796f06beedba6f545f2ac55007ed"
    ;;
  "Linux x86_64")
    HOST=linux-x86_64
    EXPECTED_SHA256="634709a5df3dcea0b6922ad6d48c426cfe92987f1457c4a13e678ab4915cf1ab"
    ;;
  "Linux aarch64")
    HOST=linux-arm64
    EXPECTED_SHA256="db755c912a1de54152ba1cb7bebcc0cf7266356416df4f29e650df3bae96a387"
    ;;
  *)
    printf 'ci-install-blood.sh: no prebuilt Blood %s for %s\n' "$VER" "$(uname -sm)" >&2
    exit 1
    ;;
esac

download() {
  local name="blood-${VER}-${HOST}.tar.gz"
  local url="https://github.com/${REPO}/releases/download/${TAG}/${name}"
  local tmp_base="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
  mkdir -p "$tmp_base"
  TMP_DL="$(mktemp -d "${tmp_base%/}/bloodshot-tc.XXXXXX")"
  local archive="$TMP_DL/$name"
  printf 'Downloading %s from %s (%s)...\n' "$name" "$REPO" "$TAG" >&2
  if ! command -v curl >/dev/null || ! curl -fsSL --proto '=https' --tlsv1.2 -o "$archive" "$url"; then
    rm -f "$archive"
    if ! command -v gh >/dev/null || ! gh release download "$TAG" -R "$REPO" -p "$name" -D "$TMP_DL"; then
      printf 'ci-install-blood.sh: failed to download %s\n' "$url" >&2
      exit 1
    fi
  fi

  local sha=(shasum -a 256)
  if command -v sha256sum >/dev/null; then sha=(sha256sum); fi
  if ! printf '%s  %s\n' "$EXPECTED_SHA256" "$archive" | "${sha[@]}" -c - >/dev/null; then
    echo "ci-install-blood.sh: SHA-256 checksum verification failed for $name" >&2
    exit 1
  fi

  mkdir -p "$STAGE/toolchain/bin"
  tar -xzf "$archive" -C "$STAGE/toolchain/bin"
  chmod +x "$STAGE/toolchain/bin/blood"
  if [[ ! -s "$STAGE/toolchain/bin/std-store/sysroot.k2" ]]; then
    echo "ci-install-blood.sh: incomplete toolchain archive (missing std-store/sysroot.k2)" >&2
    exit 1
  fi
  printf '%s\n' "$EXPECTED_SHA256" > "$STAGE/toolchain/.sha256"
  rm -rf "$DEST"
  mv "$STAGE/toolchain" "$DEST"
}

mkdir -p "$ROOT/.toolchain"
STAGE="$ROOT/.toolchain/.install-${VER}"
if ! mkdir -m 700 "$STAGE"; then
  echo "ci-install-blood.sh: check for another setup before removing $STAGE" >&2
  exit 1
fi
TMP_DL=""
trap 'rm -rf "$STAGE" ${TMP_DL:+"$TMP_DL"}' EXIT

if [[ ! -x "$DEST/bin/blood" || ! -s "$DEST/bin/std-store/sysroot.k2" ||
      ! -f "$DEST/.sha256" || "$(cat "$DEST/.sha256")" != "$EXPECTED_SHA256" ]]; then
  download
fi

if [[ $FETCH_PKG == 1 ]]; then
  (
    cd "$ROOT"
    BLOOD_STD_STORE="$DEST/bin/std-store" BLOOD_TOOLCHAIN_AUTO=1 "$DEST/bin/blood" pkg fetch
  )
fi
printf 'Blood %s ready (%s).\n' "$VER" "$HOST" >&2

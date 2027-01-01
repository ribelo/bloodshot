#!/usr/bin/env bash
# Verify that bloodshot can be consumed as a normal root `blood pkg` Git dependency
# from an empty folder outside this repository, with NO `path:` and NO `.Net` capability.
# Usage: bash scripts/check-consumer.sh [--build [out.png]]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/resolve-blood.sh
source "$ROOT/scripts/resolve-blood.sh"

DO_BUILD=0
OUT_PNG=""
if [[ "${1:-}" == "--build" ]]; then
  DO_BUILD=1
  OUT_PNG="${2:-}"
  shift $(( $# >= 2 ? 2 : 1 ))
fi
if [[ $# -ne 0 ]]; then
  echo "usage: $0 [--build [out.png]]" >&2
  exit 2
fi

REV="$(git -C "$ROOT" rev-parse HEAD)"
TMP_BASE="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
WORK="$(mktemp -d "${TMP_BASE%/}/bloodshot-consumer.XXXXXX")"
CACHE="$(mktemp -d "${TMP_BASE%/}/bloodshot-consumer-cache.XXXXXX")"
chmod 700 "$WORK" "$CACHE"
trap 'rm -rf "$WORK" "$CACHE"' EXIT

cat > "$WORK/package.blood" <<EOF
Package {
    name: "my_film"
    toolchain: "0.0.30"
    entry: "my_film.main"
    caps: [.Fs, .Process, .Clock, .Env, .Stdio, .Scheduler]
    deps: [
        Dep {
            name: "bloodshot"
            source: .Git { url: "file://${ROOT}", rev: "${REV}" }
            caps: [.Fs, .Process, .Clock, .Env, .Stdio, .Scheduler]
            allow_ffi: true
        }
        Dep {
            name: "ui"
            source: .Blood
            allow_ffi: true
            allow_callbacks: ["blood_ui_live_relayout_cb"]
        }
    ]
}
EOF

sed 's/^namespace bloodshot\.celadon$/namespace my_film/' \
  "$ROOT/examples/flagship/celadon.blood" > "$WORK/my_film.blood"

cat > "$WORK/my_film_tests.blood" <<'EOF'
namespace my_film

test "consumer exercises bloodshot and film scene APIs" {
    let .Some(fps) = bloodshot.Fps.check(60u32) else { assert false; return }
    let scene = celadon_scene()?
    assert scene.title == "Celadon"
    assert scene.spec.fps == fps && scene.duration_ns > 0

    let words: Vec<bloodshot.CaptionWord> = [
        bloodshot.CaptionWord { text: "Celadon", start_ns: bloodshot.ms(0), end_ns: bloodshot.ms(400) },
        bloodshot.CaptionWord { text: "cup", start_ns: bloodshot.ms(400), end_ns: bloodshot.ms(800) },
    ]
    let opts = bloodshot.CaptionChunkOptions {}
    let chunks = bloodshot.group_caption_chunks(words.view_of(), opts)
    assert chunks.len() == 1
    let .Some(act) = bloodshot.caption_at(chunks.view_of(), bloodshot.ms(500), opts) else {
        assert false
        return
    }
    assert act.active_word_index == .Some(1)
    let cues = bloodshot.caption_chunks_to_cues(chunks.view_of(), opts)
    assert bloodshot.format_srt(cues.view_of()).contains("Celadon cup")
}
EOF

bs_resolve_blood "$ROOT"
if [[ -z "${BLOOD:-}" ]]; then
  echo "check-consumer.sh: blood compiler not found" >&2
  exit 1
fi
if [[ "${OSTYPE:-}" == linux* && -f "$ROOT/scripts/lib/wgpu.sh" ]]; then
  # shellcheck source=scripts/lib/wgpu.sh
  source "$ROOT/scripts/lib/wgpu.sh"
  bs_setup_linux_wgpu
fi

(
  cd "$WORK"
  export BLOOD_CACHE_DIR="$CACHE"
  export BLOOD_PKG_ALLOW_LOCAL=1
  "$BLOOD" pkg lock
  "$BLOOD" pkg fetch
  "$BLOOD" check my_film.blood
  BLOOD_RT_NOCACHE=1 "$BLOOD" test my_film_tests.blood
  if [[ "$DO_BUILD" -eq 1 ]]; then
    "$BLOOD" build my_film.main -o "$WORK/my_film"
    "$WORK/my_film" --still "$WORK/cup.png" --at f57
    test -s "$WORK/cup.png"
    if [[ -n "$OUT_PNG" ]]; then
      cp "$WORK/cup.png" "$OUT_PNG"
    fi
  fi
)
echo "check-consumer.sh: OK (rev=${REV:0:12}, build=${DO_BUILD})"

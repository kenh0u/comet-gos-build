#!/usr/bin/env bash
# build-kernel.sh <dist_dir> — comet-nixos カーネルを kleaf でビルドし dist を出力する
#
# 前提: comet-gos-nixos-kernel のパッチと ksu ソースを適用済みのツリー
#   環境変数:
#     COMET_KERNEL_TREE  aosp/ を含む kernel tree (必須)
#     KLEAF_ENV          kleaf-env.sh のパス (既定: この repo の nixos-host/kleaf-env.sh)
set -uo pipefail
K="${COMET_KERNEL_TREE:?set COMET_KERNEL_TREE to the kernel tree containing aosp/}"
OUT="${1:?usage: build-kernel.sh <dist_dir>}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
LOG="${LOG:-$OUT.log}"

cd "$K/aosp" || exit 1
mkdir -p "$OUT"
export KLEAF_REPO_MANIFEST="${KLEAF_REPO_MANIFEST:-$K/aosp_manifest.xml}"
timeout 2400 "${KLEAF_ENV:-$HERE/nixos-host/kleaf-env.sh}" ./tools/bazel run \
  --config=stamp --config=comet --lto=full --disable_slab_canary \
  --spawn_strategy=processwrapper-sandbox \
  //private/devices/google/comet:zumapro_comet_dist -- \
  --dist_dir="$OUT" \
  2>&1 | tee "$LOG" | tail -3
rc=${PIPESTATUS[0]}
echo "[build-kernel] bazel rc=$rc"
[ $rc -eq 0 ] && echo "Image.lz4 md5: $(md5sum "$OUT/Image.lz4" 2>/dev/null | cut -d' ' -f1)" | tee -a "$LOG"
exit $rc

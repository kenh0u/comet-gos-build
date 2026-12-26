#!/usr/bin/env bash
# run-build-gos.sh — GrapheneOS フルビルド (grapheneos_comet-user) 用 bwrap ラッパー
#
# NixOS ホストでの AOSP ビルドは run-build-los.sh と同じ方針:
#   - /bin は fakebin（nix store への symlink 群）、/usr は tmpfs + glibc dev bind
#   - nix-ld の libxml2 問題回避に nixld shim を bind
#   - podman(rootless) はイメージ層の overlay で userxattr により
#     cp -p (security.capability) が EINVAL で失敗するため不採用。bwrap 直使用。
#   - /bin/bash が無いので shebang /bin/bash のスクリプト(make_key 等)は
#     この fakebin 経由で実行する必要がある → bwrap 内で動かす。
#
# 使い方:
#   scripts/run-build-gos.sh shell            # インタラクティブ
#   scripts/run-build-gos.sh build [_JOBS]    # lunch grapheneos_comet-user && m
#   scripts/run-build-gos.sh otatools         # m otatools-package
#   scripts/run-build-gos.sh release [BN]     # generate-release.sh
#   GOS_SCRIPT='<cmd>' scripts/run-build-gos.sh exec   # 任意コマンドをbwrap内で再パース実行
set -o pipefail

PROJ="${COMET_GOS_WORK:?set COMET_GOS_WORK to a scratch dir holding fakebin/ and nixld-lib/}"
ROOT="${GOS_TREE:?set GOS_TREE to the GrapheneOS source tree}"
JOBS="${2:-16}"

FAKEBIN="${FAKEBIN:-$PROJ/fakebin}"
FAKEUSRBIN="${FAKEUSRBIN:-$PROJ/fakeusrbin}"
NIXOS_HOST="$(cd "$(dirname "$0")/.." && pwd)/nixos-host"
[ -x "$FAKEBIN/bash" ] || FAKEUSRBIN="$FAKEUSRBIN" "$NIXOS_HOST/mkfakebin.sh" "$FAKEBIN"

GLIBC_DEV="$(nix eval --raw nixpkgs#glibc.dev 2>/dev/null)" || { echo "nix eval glibc.dev failed" >&2; exit 1; }
GLIBC_OUT="$(nix eval --raw nixpkgs#glibc 2>/dev/null)" || { echo "nix eval glibc failed" >&2; exit 1; }
NIXLD_REAL="$(readlink -f /run/current-system/sw/share/nix-ld/lib)"
NIXLD_SHIM="${NIXLD_SHIM:-$PROJ/nixld-lib}"
# shim の有無は ld.so で判定する (nix-ld の lib に libc.so.6 は無く、
# それで判定すると毎回作り直しになる)。旧形式の shim (リンク先が
# $NIXLD_REAL 配下で、bind すると bwrap 内で自己参照になる) が残って
# いたら作り直す。外から見ると旧形式のリンクも正常に解決してしまう
# ため、リンク先が $NIXLD_REAL 配下かどうかで判定する。リンク先の
# 実体が GC 等で消えたリンク切れも作り直しの対象にする。
nixld_shim_ok=0
if [ -e "$NIXLD_SHIM/ld.so" ]; then
  nixld_shim_ok=1
  for l in "$NIXLD_SHIM"/*; do
    [ -e "$l" ] || { nixld_shim_ok=0; break; }
    t="$(readlink "$l" 2>/dev/null)" || continue
    case "$t" in "$NIXLD_REAL"/*) nixld_shim_ok=0; break ;; esac
  done
fi
[ "$nixld_shim_ok" = 1 ] || "$NIXOS_HOST/mknixldlib.sh" "$NIXLD_SHIM"

MODE="${1:-shell}"
GOS_SCRIPT="${GOS_SCRIPT:-}"
JOBS="${JOBS:-16}"
BUILD_NUMBER="${2:-$(date +%Y%m%d)00}"
BUILD_PRODUCTS="vendorbootimage vendorkernelbootimage target-files-package"
VARIANT="${GOS_VARIANT:-user}"
LUNCH="comet-cur-$VARIANT"
case "$MODE" in
  shell)    GOS_SCRIPT='exec /bin/bash --norc -i' ;;
  build)    GOS_SCRIPT="source build/envsetup.sh && lunch $LUNCH && m -j$JOBS $BUILD_PRODUCTS" ;;
  otatools) GOS_SCRIPT="source build/envsetup.sh && lunch $LUNCH && m otatools-package -j$JOBS" ;;
  finalize) GOS_SCRIPT="source build/envsetup.sh && lunch $LUNCH && BUILD_NUMBER=$BUILD_NUMBER script/finalize.sh" ;;
  release)  GOS_SCRIPT="source build/envsetup.sh && lunch $LUNCH && export password=\"\" && BUILD_NUMBER=$BUILD_NUMBER script/generate-release.sh comet $BUILD_NUMBER" ;;
  exec)     [ -n "$GOS_SCRIPT" ] || { echo "usage: GOS_SCRIPT='<cmd>' $0 exec" >&2; exit 1; } ;;
  *) echo "usage: $0 shell|build|otatools|finalize|release [BUILD_NUMBER]" >&2; exit 1 ;;
esac

exec env \
  GOS_SCRIPT="$GOS_SCRIPT" \
  GOS_ROOT="$ROOT" \
  LC_ALL=C LANG=C \
  bwrap \
  --dev-bind / / \
  --bind "$FAKEBIN" /bin \
  --tmpfs /usr \
  --bind "$FAKEUSRBIN" /usr/bin \
  --ro-bind "$GLIBC_DEV/include" /usr/include \
  --ro-bind "$GLIBC_OUT/lib" /usr/lib \
  --ro-bind "$NIXLD_SHIM" "$NIXLD_REAL" \
  -- /bin/bash -c 'cd "$GOS_ROOT" || exit 1; exec /bin/bash -c "$GOS_SCRIPT"'

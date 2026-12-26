#!/usr/bin/env bash
# build-gos.sh — GrapheneOS user 版の OS をビルドする (target-files-package + otatools-package)
# run-build-gos.sh の bwrap 構成を、$PROJ と $GOS_TREE を引数化した形にしたもの。
set -uo pipefail
PROJ="${PROJ:?set PROJ to the scratch dir holding fakebin/ fakeusrbin/ nixld-lib/}"
ROOT="${GOS_TREE:?set GOS_TREE to the GrapheneOS source tree}"
FAKEBIN="$PROJ/fakebin"; FAKEUSRBIN="$PROJ/fakeusrbin"; NIXLD_SHIM="$PROJ/nixld-lib"
NIXOS_HOST="$(cd "$(dirname "$0")/.." && pwd)/nixos-host"
[ -x "$FAKEBIN/bash" ] || FAKEUSRBIN="$FAKEUSRBIN" "$NIXOS_HOST/mkfakebin.sh" "$FAKEBIN"
GLIBC_DEV="$(nix eval --raw nixpkgs#glibc.dev)"; GLIBC_OUT="$(nix eval --raw nixpkgs#glibc)"
NIXLD_REAL="$(readlink -f /run/current-system/sw/share/nix-ld/lib)"
# nixld shim の判定と作り直しは run-build-gos.sh と同じ (ld.so で判定し、
# 旧形式の自己参照リンクが残っていたら作り直す)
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
BN="${1:?build number (out/soong/build_number.txt に書き込む)}"; JOBS="${2:-16}"
case "$BN" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;; *) echo "BN must be YYYYMMDDNN" >&2; exit 1;; esac
export LC_ALL=C LANG=C
bwrap --dev-bind / / --bind "$FAKEBIN" /bin --tmpfs /usr --bind "$FAKEUSRBIN" /usr/bin \
  --ro-bind "$GLIBC_DEV/include" /usr/include --ro-bind "$GLIBC_OUT/lib" /usr/lib \
  --ro-bind "$NIXLD_SHIM" "$NIXLD_REAL" \
  -- /bin/bash -c "cd '$ROOT' && source build/envsetup.sh && lunch comet-cur-user && export BUILD_NUMBER=$BN && mkdir -p out/soong && printf '%s\\n' '$BN' > out/soong/build_number.txt && m -j$JOBS vendorbootimage vendorkernelbootimage target-files-package otatools-package"

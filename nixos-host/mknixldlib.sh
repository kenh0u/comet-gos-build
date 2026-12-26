#!/usr/bin/env bash
# mknixldlib.sh — run-build-gos.sh が使う nixld shim ($PROJ/nixld-lib) を構築する。
#
# run-build-gos.sh は nix-ld の lib ディレクトリ (/run/current-system/sw/
# share/nix-ld/lib) の上にこのディレクトリを bind して、libxml2 だけを
# 見せないようにする (nix-ld 同梱の libxml2 が AOSP ホストツールと競合
# するための回避)。中身は実 lib への symlink 群で、libxml2* のみ除外する。
#
# symlink の向き先は readlink -f で実体 (nix store 内のパス) まで解決する。
# lib ディレクトリ内のパスをそのまま指すと、bind で同ディレクトリに
# 重ねたときにリンクが自分自身を指して ELOOP になり、bwrap 内で
# nix-ld 経由のバイナリ (ninja 等の prebuilt) が全て起動しなくなる。
set -euo pipefail

OUT="${1:-${NIXLD_SHIM:-$(cd "$(dirname "$0")" && pwd)/nixld-lib}}"
SRC="${NIXLD_REAL:-$(readlink -f /run/current-system/sw/share/nix-ld/lib)}"
[ -d "$SRC" ] || { echo "nix-ld lib dir not found: $SRC" >&2; exit 1; }
mkdir -p "$OUT"
for f in "$SRC"/*; do
  b="$(basename "$f")"
  case "$b" in libxml2*) continue ;; esac
  ln -sfn "$(readlink -f "$f")" "$OUT/$b"
done
echo "OK: $OUT 構築完了 ($(ls "$OUT" | wc -l) エントリ, libxml2 を除く)"

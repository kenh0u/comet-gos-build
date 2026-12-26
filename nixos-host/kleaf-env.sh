#!/usr/bin/env bash
# kleaf-env.sh — NixOS上でGoogleプリビルトツールチェーン(AOSP/GS カーネルビルド)を動かすラッパー。
#
# 設計:
#   - ホストルートを --dev-bind / / で丸ごと使い、/bin だけ work/fakebin に差し替える
#   - fakebin は永続ディレクトリ(実体は nix store への symlink)なので、
#     bazelが出力として作る /bin/* symlink がbwrap再起動後も無効化されない
#   - /lib64/ld-linux-x86-64.so.2 はホストの nix-ld が解決済み
#
# 使い方: ./kleaf-env.sh <コマンド...>   (cwd を継承する)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
FAKEBIN="$ROOT/fakebin"

if [ ! -x "$FAKEBIN/bash" ]; then
  "$ROOT/mkfakebin.sh" >&2
fi

# ベンダーモジュール(gxp/edgetpu等)のMakefileが /usr/bin/git を直参照する。
# ホストの /usr/bin は root 所有でファイル追加できないため、ディレクトリごと
# 差し替える（NixOS の /usr/bin は env 程度しか無いので env も用意する）。
FAKEUSRBIN="$ROOT/fakeusrbin"
mkdir -p "$FAKEUSRBIN"
if [ ! -e "$FAKEUSRBIN/env" ] && command -v env >/dev/null 2>&1; then
  ln -sfn "$(readlink -f "$(command -v env)")" "$FAKEUSRBIN/env"
fi
if [ ! -e "$FAKEUSRBIN/git" ] && command -v git >/dev/null 2>&1; then
  ln -sfn "$(readlink -f "$(command -v git)")" "$FAKEUSRBIN/git"
fi

# NixOS には /usr/include が無い。scripts/unifdef 等のホストツールビルドが
# sys/types.h を要求するため glibc dev を bind する(run-build-los.sh と同一の方針)。
GLIBC_DEV="$(nix eval --raw nixpkgs#glibc.dev 2>/dev/null)" || { echo "nix eval glibc.dev failed" >&2; exit 1; }
GLIBC_OUT="$(nix eval --raw nixpkgs#glibc 2>/dev/null)" || { echo "nix eval glibc failed" >&2; exit 1; }

# /usr/lib は glibc の .so に加えて gcc runtime (crtbeginS.o, libgcc, libgcc_s) への
# symlink を並べた一時ディレクトリにする。clang は --rtlib=compiler-rt でもホスト用
# リンクで /usr/lib/gcc/<triple>/<ver> を探すため (Ubuntu なら最初からある)。
# 両方の triple 名 (nix: x86_64-unknown-linux-gnu, clang 既定: x86_64-pc-linux-gnu) で見せる。
GCC_LIB="$(ls -d "$(nix eval --raw nixpkgs#gcc.cc)"/lib/gcc/*/15.* 2>/dev/null | head -1 || true)"
USR_LIB_ARGS=(--ro-bind "$GLIBC_OUT/lib" /usr/lib)
if [ -n "$GCC_LIB" ]; then
  USRLIB="$(mktemp -d /tmp/kleaf-usrlib.XXXXXX)"
  ln -s "$GLIBC_OUT"/lib/* "$USRLIB"/
  GCC_LIBDIR="$(nix eval --raw nixpkgs#gcc.cc.lib 2>/dev/null || true)"
  [ -n "$GCC_LIBDIR" ] && ln -s "$GCC_LIBDIR"/lib/libgcc_s.so* "$USRLIB"/ 2>/dev/null || true
  mkdir -p "$USRLIB/gcc/$(basename "$(dirname "$GCC_LIB")")" "$USRLIB/gcc/x86_64-pc-linux-gnu"
  ln -s "$GCC_LIB" "$USRLIB/gcc/$(basename "$(dirname "$GCC_LIB")")/$(basename "$GCC_LIB")"
  ln -s "$GCC_LIB" "$USRLIB/gcc/x86_64-pc-linux-gnu/$(basename "$GCC_LIB")"
  USR_LIB_ARGS=(--ro-bind "$USRLIB" /usr/lib)
fi

# USRLIB の後始末は trap で行う (set -e のままでは bwrap の失敗時に
# rm まで届かず /tmp/kleaf-usrlib.* が残るため)。
trap '[ -n "${USRLIB:-}" ] && rm -rf "$USRLIB"' EXIT

set +e
bwrap \
  --dev-bind / / \
  --bind "$FAKEBIN" /bin \
  --tmpfs /usr \
  --bind "$FAKEUSRBIN" /usr/bin \
  --ro-bind "$GLIBC_DEV/include" /usr/include \
  "${USR_LIB_ARGS[@]}" \
  -- /bin/bash -c 'export LC_ALL=C LANG=C; exec "$@"' bash "$@"
rc=$?
exit $rc

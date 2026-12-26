#!/usr/bin/env bash
# mkfakebin.sh — bwrapで /bin に bind する「永続的疑似 /bin」を構築する。
#
# 要件:
#   - /bin/bash, /bin/sh が存在し、envクリア状態でも PATH=/bin:/usr/bin:... が保証される
#   - coreutils/perl/git 等が /bin から解決できる(実体は nix store の安定パスへの symlink)
#   - bwrap再起動後も同一のパス構成が保たれる(bazel出力のsymlink検証が壊れない)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
# 出力先は引数 or $FAKEBIN で指定できる (run-build-gos.sh は作業ディレクトリ
# 配下の fakebin を使う)。既定は従来どおりこのスクリプトの隣。
FAKEBIN="${1:-${FAKEBIN:-$ROOT/fakebin}}"
mkdir -p "$FAKEBIN"

NIX_BASH="$(readlink -f "$(command -v bash)")"
NIX_SH="$(readlink -f "$(command -v sh)")"

# /bin/bash, /bin/sh ラッパー（PATH保証付き）
cat > "$FAKEBIN/bash" <<'EOF'
#!/bin/__nxsh
export PATH="/bin:/usr/bin:/usr/sbin:/usr/local/bin${PATH:+:$PATH}"
exec /bin/__nxbash "$@"
EOF
cat > "$FAKEBIN/sh" <<'EOF'
#!/bin/__nxsh
export PATH="/bin:/usr/bin:/usr/sbin:/usr/local/bin${PATH:+:$PATH}"
exec /bin/__nxsh "$@"
EOF
ln -sfn "$NIX_BASH" "$FAKEBIN/__nxbash"
ln -sfn "$NIX_SH"   "$FAKEBIN/__nxsh"
chmod +x "$FAKEBIN/bash" "$FAKEBIN/sh"

# nix ツール群への symlink
PKGS=(
  coreutils sed grep find diff tar make awk gzip bzip2 xz zstd
  patch file which cpio rsync openssl unzip
  hostname ps pgrep pkill top perl python3 git curl wget
)
for p in "${PKGS[@]}"; do
  d="$(readlink -f "$(command -v "$p" 2>/dev/null || true)" 2>/dev/null || true)"
  [ -e "$d" ] || { echo "WARN: $p が見つからない" >&2; continue; }
  ln -sfn "$d" "$FAKEBIN/$p"
done

# coreutils の全コマンドを展開
CU_DIR="$(dirname "$(readlink -f "$(command -v coreutils)")")"
if [ -d "$CU_DIR" ]; then
  for f in "$CU_DIR"/*; do
    b="$(basename "$f")"
    case "$b" in bash|sh|__nxbash|__nxsh) continue ;; esac
    ln -sfn "$(readlink -f "$f")" "$FAKEBIN/$b"
  done
fi

# cp ラッパー: btrfs の default ACL に未マップ uid があると、bwrap 内で cp -p の
# setxattr が EINVAL になる。"preserving permissions" で失敗した場合のみ
# mode/timestamps 保持の単純 copy にフォールバックする (fakebin/cp を上書き)。
CU_DIR="$(dirname "$(readlink -f "$(command -v coreutils)")")"
if [ -f "$ROOT/cp-wrapper.sh" ]; then
  rm -f "$FAKEBIN/cp"  # a symlink into the nix store; cp would write through it
  cp "$ROOT/cp-wrapper.sh" "$FAKEBIN/cp"; chmod +x "$FAKEBIN/cp"
  printf '#!/bin/__nxsh\nexec %s/cp "$@"\n' "$CU_DIR" > "$FAKEBIN/__nxrealcp"; chmod +x "$FAKEBIN/__nxrealcp"
fi

# fakeusrbin: /usr/bin に bind する最小限の実体 (env と git)。
# shebang (#!/usr/bin/env) の解決に env が要り、ベンダーモジュールの
# Makefile 等は /usr/bin/git を直参照する。fakebin の隣に作る
# (kleaf-env.sh の $ROOT/fakeusrbin と同じ場所になる)。
FAKEUSRBIN="${FAKEUSRBIN:-$(dirname "$FAKEBIN")/fakeusrbin}"
mkdir -p "$FAKEUSRBIN"
for p in env git; do
  if [ ! -e "$FAKEUSRBIN/$p" ] && command -v "$p" >/dev/null 2>&1; then
    ln -sfn "$(readlink -f "$(command -v "$p")")" "$FAKEUSRBIN/$p"
  fi
done

echo "OK: $FAKEBIN 構築完了 ($(ls "$FAKEBIN" | wc -l) エントリ)"

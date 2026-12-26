#!/usr/bin/env bash
# sign-dist.sh <dist_dir>
#
# kleaf (bazel) ビルドでは DDK 由来の vendor モジュールが未署名のまま
# dist に入る (署名されるのはカーネルツリー内モジュールだけ)。
# カーネル本体と同じ鍵 (ビルドが自動生成した certs/signing_key.pem) で
# 未署名モジュールに署名してから verify-kernel.sh にかけること。
# 鍵と sign-file はカーネルツリーの bazel-out から探す
# (SIGN_FILE / SIGN_KEY / SIGN_X509 で上書き可)。
set -euo pipefail

D="$(cd "$1" && pwd)"
KTREE="${COMET_KERNEL_TREE:-$(cd "$(dirname "$0")/../.." && pwd)/kernel_pixel_6.1}"
SIGN_FILE="${SIGN_FILE:-$(find -L "$KTREE/out/bazel" -path '*kernel_aarch64*' -name sign-file -type f 2>/dev/null | head -1 || true)}"
SIGN_KEY="${SIGN_KEY:-$(find -L "$KTREE/out/bazel" -path '*kernel_aarch64/certs*' -name signing_key.pem 2>/dev/null | head -1 || true)}"
SIGN_X509="${SIGN_X509:-${SIGN_KEY%.pem}.x509}"
{ [ -n "$SIGN_FILE" ] && [ -x "$SIGN_FILE" ] && [ -f "$SIGN_KEY" ] && [ -f "$SIGN_X509" ]; } || {
  echo "signing key / sign-file not found under $KTREE/out/bazel (set SIGN_FILE/SIGN_KEY/SIGN_X509)" >&2; exit 1; }
# bazel-out の sign-file は hermetic な libcrypto-host.so を要求する
export LD_LIBRARY_PATH="$KTREE/prebuilts/kernel-build-tools/linux-x86/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
n=0
for ko in "$D"/*.ko; do
  tail -c 64 "$ko" | grep -qa '~Module signature appended~' && continue
  "$SIGN_FILE" sha256 "$SIGN_KEY" "$SIGN_X509" "$ko"
  n=$((n+1))
done
echo "signed $n module(s) in $D with $SIGN_KEY"

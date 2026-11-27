#!/usr/bin/env bash
# verify-kernel.sh <dist_dir> — dist の vmlinux にパッチの目印があるか確認する
# (patches/aosp のシリーズがツリーから脱落したままビルドされる事故の検出用。
#  2026112601〜2603 は 0010/0011/0014 が抜けていた)
#
# 環境変数 LLVM_BIN に clang prebuilt の bin/ を指すと逆アセンブルでの判定も行う。
set -uo pipefail
D="${1:?usage: verify-kernel.sh <dist_dir>}"
V="$D/vmlinux"
[ -f "$V" ] || { echo "no vmlinux in $D" >&2; exit 2; }
LLVM_BIN="${LLVM_BIN:-$(ls -d "$(dirname "$D")"/../../grapheneos-kernel-6.1/prebuilts/clang/host/linux-x86/clang-*/bin 2>/dev/null | tail -1)}"
OD="$LLVM_BIN/llvm-objdump"; NM="$LLVM_BIN/llvm-nm"
[ -x "$NM" ] || NM="$(command -v nm)"
MISS=0
ok()   { echo "  ok       $1"; }
miss() { echo "  MISSING  $1"; MISS=$((MISS+1)); }
# vmlinux 内の文字列リテラル (strings | grep だと SIGPIPE+pipefail で偽陰性になるため grep -a を使う)
has_str() { grep -a -qF -- "$1" "$V"; }
# func_calls <symbol> <callee-regex>: <symbol> の先頭 0x400 bytes 内に <callee> への bl があるか
func_calls() {
	local a; a=$("$NM" "$V" | awk -v n="$2" '$2=="t" && $3==n{print $1; exit}' | tr -d ':')
	[ -n "$a" ] || { echo "  (symbol $2 not found)" >&2; return 1; }
	[ -x "$OD" ] || return 2
	"$OD" -d "$V" --start-address=0x$a --stop-address=$(printf '0x%x' $((0x$a+0x400))) 2>/dev/null | grep -qE "$3"
}
# KernelSU は LKM (kernelsu.ko) なので vmlinux には乗らない。dist の .ko で確認。
if ls "$D"/kernelsu.ko >/dev/null 2>&1; then ok "0005-0009 KernelSU (kernelsu.ko in dist)"; else miss "0005-0009 KernelSU (kernelsu.ko)"; fi
has_str "leaking; ratelimited" && ok "0010/0014 filemap_unaccount_folio ratelimit" || miss "0010/0014 filemap_unaccount_folio ratelimit"
func_calls irq_affinity_hint_proc_show irq_affinity_hint_proc_show 'bl.*copy_from_kernel_nofault' && ok "0011 irq affinity_hint copy_from_kernel_nofault" || miss "0011 irq affinity_hint copy_from_kernel_nofault"
# 0013: static な ratelimit state はローカルシンボルに出ないため、ratelimit を置いた関数が
# ___ratelimit を呼ぶかで判定 (0013 未適用なら drm_mode_prune_invalid は printk を直接呼ぶ)
func_calls drm_mode_prune_invalid drm_mode_prune_invalid 'bl.*___ratelimit' && ok "0013 DRM prune log ratelimit" || miss "0013 DRM prune log ratelimit (optional: log ratelimit)"
func_calls udmabuf_vm_fault udmabuf_vm_fault 'bl.*vmf_insert_pfn' && ok "0016 udmabuf vmf_insert_pfn" || miss "0016 udmabuf vmf_insert_pfn"
[ $MISS -eq 0 ] || { echo "$MISS patch marker(s) missing from $V" >&2; exit 1; }
echo "all patch markers present in $V"

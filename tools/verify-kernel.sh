#!/usr/bin/env bash
# verify-kernel.sh <dist_dir> — dist の vmlinux にパッチの目印があるか、および
# 全 .ko のモジュール署名・(適用済みの場合は)方案 C' modules.load を確認する。
#
# 環境変数 LLVM_BIN に clang prebuilt の bin/ を指すと逆アセンブルでの判定も行う。
set -uo pipefail
D="${1:?usage: verify-kernel.sh <dist_dir>}"
V="$D/vmlinux"
[ -f "$V" ] || { echo "no vmlinux in $D" >&2; exit 2; }
LLVM_BIN="${LLVM_BIN:-$(ls -d "$(dirname "$D")"/../../grapheneos-kernel-6.1*/prebuilts/clang/host/linux-x86/clang-r*/bin 2>/dev/null | tail -1)}"
[ -n "$LLVM_BIN" ] || LLVM_BIN="$(ls -d "$(dirname "$D")"/../../grapheneos-kernel-6.1*/prebuilts/clang/host/linux-x86/clang-*/bin 2>/dev/null | tail -1)"
OD="${LLVM_BIN:+$LLVM_BIN/llvm-objdump}"
NM="${LLVM_BIN:+$LLVM_BIN/llvm-nm}"
[ -n "$NM" ] && [ -x "$NM" ] || NM="$(command -v llvm-nm || command -v nm || true)"
[ -n "$OD" ] && [ -x "$OD" ] || OD="$(command -v llvm-objdump || true)"
MISS=0
ok()   { echo "  ok       $1"; }
opt()  { echo "  optional $1 (not applied)"; }
miss() { echo "  MISSING  $1"; MISS=$((MISS+1)); }
# vmlinux 内の文字列リテラル (strings | grep だと SIGPIPE+pipefail で偽陰性になるため grep -a を使う)
has_str() { grep -a -qF -- "$1" "$V"; }
# func_calls <symbol> <callee-regex>: <symbol> の先頭 0x400 bytes 内に <callee> への bl があるか
func_calls() {
	local sym="$1" pat="$2" a
	if [ -z "$NM" ] || [ -z "$OD" ]; then
		echo "  (llvm-nm/llvm-objdump not found; set LLVM_BIN)" >&2
		return 2
	fi
	a=$("$NM" "$V" | awk -v n="$sym" '$2=="t" && $3==n{print $1; exit}' | tr -d ':')
	[ -n "$a" ] || { echo "  (symbol $sym not found)" >&2; return 1; }
	"$OD" -d "$V" --start-address=0x$a --stop-address=$(printf '0x%x' $((0x$a+0x400))) 2>/dev/null | grep -qE "$pat"
}
# KernelSU は LKM (kernelsu.ko) なので vmlinux には乗らない。dist の .ko で確認。
if ls "$D"/kernelsu.ko >/dev/null 2>&1; then ok "0005-0009 KernelSU (kernelsu.ko in dist)"; else miss "0005-0009 KernelSU (kernelsu.ko)"; fi
has_str "leaking; ratelimited" && ok "0010/0014 filemap_unaccount_folio ratelimit" || miss "0010/0014 filemap_unaccount_folio ratelimit"
func_calls irq_affinity_hint_proc_show 'bl.*copy_from_kernel_nofault' && ok "0011 irq affinity_hint copy_from_kernel_nofault" || miss "0011 irq affinity_hint copy_from_kernel_nofault"
# 0013: static な ratelimit state はローカルシンボルに出ないため、ratelimit を置いた関数が
# ___ratelimit を呼ぶかで判定 (0013 未適用なら drm_mode_prune_invalid は printk を直接呼ぶ)
func_calls drm_mode_prune_invalid 'bl.*___ratelimit' && ok "0013 DRM prune log ratelimit" || opt "0013 DRM prune log ratelimit"
func_calls udmabuf_vm_fault 'bl.*vmf_insert_pfn' && ok "0016 udmabuf vmf_insert_pfn" || miss "0016 udmabuf vmf_insert_pfn"

# 全 .ko のモジュール署名チェック (未署名が残っていると lockdown 下で bootloop する)
total_ko=0; unsigned_ko=0
for ko in "$D"/*.ko; do
	[ -f "$ko" ] || continue
	total_ko=$((total_ko + 1))
	tail -c 64 "$ko" | grep -qa '~Module signature appended~' || unsigned_ko=$((unsigned_ko + 1))
done
if [ "$total_ko" -gt 0 ] && [ "$unsigned_ko" -eq 0 ]; then
	ok "module signatures ($total_ko/$total_ko signed)"
else
	miss "module signatures ($unsigned_ko/$total_ko unsigned; sign with build's signing_key.pem)"
fi

[ $MISS -eq 0 ] || { echo "$MISS check(s) failed for $D" >&2; exit 1; }
echo "all required checks passed in $D"

#!/bin/__nxsh
# cp ラッパー: "preserving permissions" で失敗した場合のみ tar 経由で再実行する
# (btrfs の system.posix_acl_access に未マップ uid があると bwrap 内で setxattr が EINVAL)
REAL=/bin/__nxrealcp
export PATH="/bin:/usr/bin:/usr/sbin:/usr/local/bin${PATH:+:$PATH}"
out=$("$REAL" "$@" 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q "preserving permissions"; then
  # 単一 src → dst のみ対応。mode/timestamps は保持、ACL/xattr は破棄
  src=""; dst=""; args=()
  for a in "$@"; do
    case "$a" in
      -*) args+=("$a") ;;
      *) if [ -z "$src" ]; then src="$a"; else dst="$a"; fi ;;
    esac
  done
  if [ -n "$src" ] && [ -n "$dst" ]; then
    "$REAL" "${args[@]}" "$src" "$dst" || exit $?
    chmod --reference="$src" "$dst" 2>/dev/null; touch -r "$src" "$dst" 2>/dev/null
    exit 0
  fi
  echo "cp-wrapper: giving up: cp $*" >&2; printf '%s\n' "$out" >&2; exit $rc
fi
[ -n "$out" ] && printf '%s\n' "$out" >&2
exit $rc

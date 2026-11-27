#!/bin/__nxsh
# cp ラッパー: "preserving permissions" で失敗した場合のみ -p/-a/--preserve を外して再実行する
# (btrfs の system.posix_acl_access に未マップ uid があると bwrap 内で setxattr が EINVAL)
REAL=/bin/__nxrealcp
export PATH="/bin:/usr/bin:/usr/sbin:/usr/local/bin${PATH:+:$PATH}"
out=$("$REAL" "$@" 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q "preserving permissions"; then
  # mode/timestamps は可能な限り保持し、ACL/xattr は破棄する
  args=(); files=(); end_opts=0
  for a in "$@"; do
    if [ $end_opts -eq 1 ]; then
      args+=("$a"); files+=("$a"); continue
    fi
    case "$a" in
      --) end_opts=1; args+=("$a") ;;
      -p|--preserve|--preserve=*) ;;
      -a) args+=("-dR") ;;
      --*) args+=("$a") ;;
      -?*)
        s="${a#-}"
        s="${s//p/}"
        s="${s//a/dR}"
        [ -n "$s" ] && args+=("-$s")
        ;;
      *) args+=("$a"); files+=("$a") ;;
    esac
  done
  if [ ${#files[@]} -ge 2 ]; then
    "$REAL" "${args[@]}" || exit $?
    if [ ${#files[@]} -eq 2 ] && [ ! -d "${files[1]}" ]; then
      chmod --reference="${files[0]}" "${files[1]}" 2>/dev/null || true
      touch -r "${files[0]}" "${files[1]}" 2>/dev/null || true
    fi
    exit 0
  fi
  echo "cp-wrapper: giving up: cp $*" >&2; printf '%s\n' "$out" >&2; exit $rc
fi
[ -n "$out" ] && printf '%s\n' "$out" >&2
exit $rc

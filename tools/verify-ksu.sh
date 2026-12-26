#!/usr/bin/env bash
# verify-ksu.sh — OTA 適用後の実機状態を user 版 adb shell の権限で確認できる範囲で出力する
S="${ANDROID_SERIAL:-}"
ADB=(adb); [ -n "$S" ] && ADB=(adb -s "$S")
timeout 20 "${ADB[@]}" shell '
echo "vbstate=$(getprop ro.boot.verifiedbootstate) locked=$(getprop ro.boot.flash.locked) type=$(getprop ro.build.type) slot=$(getprop ro.boot.slot_suffix) incr=$(getprop ro.build.version.incremental)"
echo "uname=$(uname -r)"
ls -laZ /system/bin/ksud
/system/bin/ksud debug info 2>&1 | head -12
pm list packages | grep -i "kernelsu\|termux"
'

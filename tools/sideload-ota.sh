#!/usr/bin/env bash
# sideload-ota.sh - relocked 端末へ OTA zip を sideload する
# 端末は Recovery で「Apply update from ADB」を選択済みであること。
set -uo pipefail
S="${ANDROID_SERIAL:-}"
Z="${1:?usage: sideload-ota.sh <comet-ota_update-*.zip>}"
if [ -z "$S" ]; then
  S=$(timeout 5 adb devices | awk '$2=="sideload"{print $1; exit}')
fi
st=$(timeout 5 adb devices | awk -v s="$S" '$1==s{print $2}')
[ "$st" = "sideload" ] || { echo "device state: '${st:-none}' (need sideload)"; exit 1; }
adb -s "$S" sideload "$Z" 2>&1 | tr '\r' '\n' | tail -2
rc=${PIPESTATUS[0]}
echo "sideload rc=$rc"
exit $rc

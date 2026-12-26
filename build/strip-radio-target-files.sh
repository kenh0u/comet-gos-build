#!/usr/bin/env bash
# strip-radio-target-files.sh — target_files.zip から modem/radio と baseband 要件を除去する
# Usage: strip-radio-target-files.sh <input-target_files.zip> <output-target_files.zip>
set -euo pipefail

IN="$(readlink -f "${1:?input target_files.zip}")"
OUT="$(readlink -f "${2:?output target_files.zip}")"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cp -f "$IN" "$OUT"

# Remove modem/radio images from RADIO/
zip -q -d "$OUT" RADIO/modem.img RADIO/radio.img

# Strip 'modem' from META/ab_partitions.txt and 'require version-baseband=' from OTA/android-info.txt
unzip -q "$OUT" META/ab_partitions.txt OTA/android-info.txt -d "$TMP"
grep -vx 'modem' "$TMP/META/ab_partitions.txt" > "$TMP/META/ab_partitions.txt.new"
mv "$TMP/META/ab_partitions.txt.new" "$TMP/META/ab_partitions.txt"

grep -v '^require version-baseband=' "$TMP/OTA/android-info.txt" > "$TMP/OTA/android-info.txt.new"
mv "$TMP/OTA/android-info.txt.new" "$TMP/OTA/android-info.txt"

(cd "$TMP" && zip -q -u "$OUT" META/ab_partitions.txt OTA/android-info.txt)

echo "Stripped radio/modem from $OUT"

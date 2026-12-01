#!/usr/bin/env bash
# verify-noradio.sh — factory / install / ota_update zip に radio/modem が一切含まれないことを検証する
set -euo pipefail
REL="${1:?release directory}"
BN="${2:?build number (e.g. 2026112606-noradio)}"

python3 - "$REL" "$BN" << 'PY'
import sys, os, zipfile, io, struct

rel, bn = sys.argv[1], sys.argv[2]
fac = os.path.join(rel, f"comet-factory-{bn}.zip")
ins = os.path.join(rel, f"comet-install-{bn}.zip")
ota = os.path.join(rel, f"comet-ota_update-{bn}.zip")

def bad_basenames(names):
    res = []
    for n in names:
        base = os.path.basename(n.rstrip("/")).lower()
        if base.startswith("radio") or "modem" in base:
            res.append(n)
    return res

def has_radio_cmd(sh_txt):
    hits = []
    for line in sh_txt.splitlines():
        l = line.strip().lower()
        if l.startswith("#") or not l:
            continue
        if "flash radio" in l or "flash modem" in l or "radio-comet" in l:
            hits.append(line)
    return hits

with zipfile.ZipFile(fac) as fz:
    bad = bad_basenames(fz.namelist())
    assert not bad, f"Factory zip contains radio/modem files: {bad}"
    flash_sh = [n for n in fz.namelist() if n.endswith("flash-all.sh")][0]
    sh_txt = fz.read(flash_sh).decode()
    rhits = has_radio_cmd(sh_txt)
    assert not rhits, f"factory flash-all.sh has radio commands: {rhits}"
    img_name = [n for n in fz.namelist() if n.endswith(".zip")][0]
    with zipfile.ZipFile(io.BytesIO(fz.read(img_name))) as iz:
        ibad = bad_basenames(iz.namelist())
        assert not ibad, f"image zip contains radio/modem: {ibad}"
        ainfo = iz.read("android-info.txt").decode()
        assert "baseband" not in ainfo.lower(), f"android-info.txt still requires baseband:\n{ainfo}"
        print(f"[PASS] {os.path.basename(fac)}: no radio*.img, no flash radio, no modem.img, no version-baseband")
        print("--- factory flash-all.sh (fastboot commands) ---")
        for line in sh_txt.splitlines():
            if line.startswith(("fastboot ", "sleep ")):
                print("  ", line)
        print("--- image android-info.txt ---")
        print(ainfo.strip())

with zipfile.ZipFile(ins) as iz:
    bad = bad_basenames(iz.namelist())
    assert not bad, f"Install zip contains radio/modem files: {bad}"
    flash_sh = [n for n in iz.namelist() if n.endswith("flash-all.sh")][0]
    sh_txt = iz.read(flash_sh).decode()
    rhits = has_radio_cmd(sh_txt)
    assert not rhits, f"install flash-all.sh has radio commands: {rhits}"
    print(f"[PASS] {os.path.basename(ins)}: no radio/modem files, no flash radio")

with zipfile.ZipFile(ota) as oz:
    with oz.open("payload.bin") as pf:
        hdr = pf.read(24)
        magic, ver, mlen, mslen = struct.unpack(">4sQQI", hdr)
        manifest = pf.read(mlen)
        known = [b"boot", b"init_boot", b"vendor_boot", b"vendor_kernel_boot", b"dtbo", b"pvmfw",
                 b"system", b"system_ext", b"product", b"vendor", b"system_dlkm", b"vendor_dlkm",
                 b"vbmeta", b"modem", b"radio", b"bootloader",
                 b"abl", b"bl1", b"bl2", b"bl31", b"gsa", b"gsa_bl1", b"ldfw", b"pbl", b"tzsw", b"gcf"]
        found = [k.decode() for k in known if (bytes([0x0a, len(k)]) + k) in manifest]
        assert "modem" not in found and "radio" not in found, f"OTA payload contains modem/radio: {found}"
        print(f"[PASS] {os.path.basename(ota)}: payload.bin partitions ({len(found)}): {', '.join(found)}")
PY

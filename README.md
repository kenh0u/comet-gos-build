# comet-gos-build — GrapheneOS (Pixel 9 Pro Fold / comet) をカスタムカーネルでビルドするための手順と差分

[comet-gos-nixos-kernel](https://github.com/kenh0u/comet-gos-nixos-kernel) のカーネルを組み込んだ GrapheneOS を、
NixOS ホストでビルドし、relocked な `user` 端末へ Recovery の `adb sideload` で更新するまでに必要なものをまとめたリポジトリです。

対象: Pixel 9 Pro Fold (`comet`), GrapheneOS `2026113000` (Android 17 QPR2 / Linux `6.1.193`)

> **検証状況**: `user` 版 `2026112603` を `flash-all.sh` (wipe + relock) で導入し、以後 Recovery からの無 wipe OTA を 3 回適用済み。
> `verifiedbootstate=yellow`, `flash.locked=1` のまま KernelSU が full モードで動作しています。
> `2026112604` (udmabuf panic 修正カーネル) はビルド・OTA 生成まで完了、**実機適用は未着手**。
> `2026113000` 系はカーネル側の検証 (kleaf ビルド、署名、`verify-kernel.sh` 全項目 ok) まで完了していますが、**OS ビルドと実機ブート確認は未実施**です。

### Android 17 QPR2 (`2026113000`+) 向けの補足

- `gmscompat-processes.diff` は上流 `2026102100` 以降で本家取り込み済みのため廃止し、`archive/legacy-os-patches/` へ移した（適用しないでください）。
- `otatools.zip` の出力先: `out/target/product/comet/otatools.zip` ではなく `out/soong/.intermediates/build/make/tools/otatools_package/otatools-package/linux_glibc_x86_64/gen/otatools.zip` に生成されます。
- `modules.load`: 現行カーネルの kleaf `dist` には USB/CAN/BT `.ko` と `kernel/drivers/kernelsu/kernelsu.ko` が既に含まれます。`modules.load.diff` (A5 分の追記) は使わず、手順 3 の `modules.load-ksu.diff` で `kernelsu.ko` 行を `system_dlkm` から `vendor_kernel_boot` へ移してください。
- `setfacl`: `microdroid` の staging 等での `cp -p` `EINVAL` を防ぐため、OS ビルド前に `GOS_TREE` 全体（`out/`・`.repo/` 除く）へ `setfacl -R -b` を実行してください。

## 含まれるもの

```
build/run-build-gos.sh     GrapheneOS OS ビルドの bwrap ラッパー (build / otatools / finalize / release)
build/build-gos.sh        同上の簡易版。BN を受けて build_number.txt を書いてから m (target-files + otatools)
build/release-gos.sh      script/generate-release.sh を BN で実行 (ed25519 署名は手動、下記)
build/build-kernel.sh      kleaf でカーネルをビルドして dist を出力
nixos-host/                NixOS ホストで AOSP / kleaf を動かすための擬似 /bin 構築と bwrap ラッパー
  kleaf-env.sh            カーネルビルド用 bwrap (/usr/lib に gcc runtime を見せる)
  mkfakebin.sh            擬似 /bin を構築 (cp ラッパー込み)。出力先を引数で指定可、fakeusrbin も作る
  mknixldlib.sh           nixld-lib shim を構築 (libxml2 を除く symlink 群)
  cp-wrapper.sh           btrfs ACL で cp -p が EINVAL になる際のフォールバック
tools/verify-kernel.sh    dist の vmlinux にパッチの目印文字列があるか確認 (シリーズ脱落検出)
tools/sign-dist.sh        dist 内の未署名 .ko をこのビルドの鍵で署名
os-patches/                GrapheneOS 側に手で入れる差分
  device/google/comet-kernels/6.1/modules.load.diff   USB/CAN/BT ドライバ =m 分の modules.load 追記
  device/google/comet-kernels/6.1/modules.load-ksu.diff 方案 C′: kernelsu.ko 行を system_dlkm から vendor_kernel_boot へ移す
  vendor/google_devices/comet/ksud/Android.bp         ksud を /system/bin/ksud として同梱
  script/generate-release.sh.diff                     SKIP_RADIO=1 で radio を除外可能にする
tools/sideload-ota.sh      relocked 端末へ OTA zip を sideload
tools/verify-ksu.sh        端末の Verified Boot 状態と KSU の状態を出力
```

## 前提

- NixOS ホスト (`bwrap`, `nix`, `adb`, `fastboot`, `python3` が使えること。`mkfakebin.sh` は `python3` が無いと警告だけで進み、後段の kleaf が途中で失敗する)
- nix-ld が有効なこと (`run-build-gos.sh` 等が `/run/current-system/sw/share/nix-ld/lib` を前提にする)
- GrapheneOS のビルドに必要なディスク容量 (ツリー + `out/` で 150GB 程度)
- 署名鍵一式 (`keys/comet/`)。**このリポジトリには含まれません** (下記「署名鍵」参照)

## 手順

以降の手順は、まず次の変数を設定してから進めます (fakebin/ fakeusrbin/ nixld-lib/ は各スクリプトが初回起動時に `COMET_GOS_WORK` 配下へ自動生成します)。

```bash
export THIS_REPO=/path/to/comet-gos-build                # このリポジトリの checkout
export GOS_TREE=/path/to/grapheneos                       # 手順 1 の GrapheneOS ツリー
export COMET_KERNEL_TREE=/path/to/grapheneos-kernel-6.1   # aosp/ と aosp_manifest.xml を含むカーネルツリー (手順 2)
export COMET_GOS_WORK=/path/to/work                       # fakebin/ 等を置くスクラッチ
export PROJ=$COMET_GOS_WORK                               # build-gos.sh / release-gos.sh が参照する名前 (中身は COMET_GOS_WORK と同じ)
```

### 1. GrapheneOS ツリーを用意

GrapheneOS の [build documentation](https://grapheneos.org/build) に従い、tag `2026113000` を checkout します。
このタグの manifest では `vendor/google_devices/comet` は repo 管理下にありません。
adevtool (`vendor/adevtool`, manifest で `b1c5b441` に固定) で生成します。
`vendor/google_devices/comet/adevtool-version-check.mk` が adevtool の revision を検証するため、生成に使う adevtool は manifest の物を使ってください。

```bash
mkdir -p ~/src/grapheneos && cd ~/src/grapheneos
repo init -u https://github.com/GrapheneOS/platform_manifest.git -b tags/2026113000
repo sync -c -j16
# vendor/google_devices/comet を adevtool で生成 (GrapheneOS の build ドキュメント参照)
```

`vendor/google_devices/comet` は約 1.8GB の自動生成物です。

### 2. カーネルをビルド

[comet-gos-nixos-kernel](https://github.com/kenh0u/comet-gos-nixos-kernel) の手順に従い、パッチと KernelSU ソースを適用したツリーを用意します。

```bash
build/build-kernel.sh /path/to/dist
```

ビルド後、**未署名の `.ko` をこのビルドの鍵で署名します** (背景は comet-gos-nixos-kernel の
[署名鍵の罠](https://github.com/kenh0u/comet-gos-nixos-kernel/blob/main/docs/ksud-self-restore.md) を参照)。
kleaf ビルドでは DDK 由来の vendor モジュールが未署名のまま dist に入ります。
`tools/sign-dist.sh` が bazel-out からこのビルドの `certs/signing_key.pem` と
`scripts/sign-file` を探して未署名分を署名します (鍵はビルド毎に新規生成されます)。

```bash
tools/sign-dist.sh /path/to/dist
```

### 3. dist を OS ツリーへ反映

```bash
DIST=/path/to/dist
CK=$GOS_TREE/device/google/comet-kernels/6.1/grapheneos
cp -f "$DIST"/* "$CK"/          # dist の中身をフラットにコピー (Image.lz4, .ko, modules.load 等)
git -C "$GOS_TREE/device/google/comet-kernels/6.1" apply \
  "$THIS_REPO/os-patches/device/google/comet-kernels/6.1/modules.load-ksu.diff"
```

`modules.load-ksu.diff` は `kernelsu.ko` 行を `system_dlkm.modules.load` から
`vendor_kernel_boot.modules.load` 末尾へ移す差分です (方案 C′)。
`modules.load.diff` (A5 モジュール行の追記) は、kleaf の dist に A5 の行が
含まれていない場合 (prebuilt カーネル流用時など) にだけ使います。

dist のコピーで `modules.load` が上書きされるため、その**後**に差分を適用します。
`.ko` は Image と同一ビルドのもので揃えます (別ビルドの鍵で署名された物が混ざると lockdown で insmod が EPERM になります)。

### 3b. OS 側に ksud を同梱

`os-patches/vendor/google_devices/comet/ksud/` を OS ツリーの `vendor/google_devices/comet/` へコピーし、`comet.mk` の末尾に `PRODUCT_PACKAGES += ksud` を追記します。これが唯一の正規手順です。生成される `comet.mk` は `comet.mk.d/*.mk` を読み込まないため、`.d` 断片として置いても `ksud` はイメージに入りません (以前置いていた代替形は削除しました)。

```bash
V=$GOS_TREE/vendor/google_devices/comet
cp -r os-patches/vendor/google_devices/comet/ksud "$V"/
echo "PRODUCT_PACKAGES += ksud" >> "$V/comet.mk"
```

`ksud` バイナリは同梱していません。使用する `kernelsu.ko` と同じバージョンの公式 release から `ksud-aarch64-linux-android` を入手し、`$V/ksud/ksud` に置いてください。
検証に使った物は `SHA-256 8614de6cdc2233c71fd0d1c64381ea10fbe6658651bae9b5a8dab4fe08e6344b` です。

**手順 3 の反映後にパッチの脱落を検出する** (`2026112601`〜`2603` は旧 `0010`/`0011`/`0014` (現 A2/A4/A3) が抜けたままビルドされていました)。対象は手順 2 で署名し手順 3 で `modules.load` を編集した dist です。`LLVM_BIN` にはカーネルツリーの prebuilt clang の bin を指してください (未指定時は dist の親ディレクトリから `../../grapheneos-kernel-6.1*/prebuilts/clang/host/linux-x86/clang-*/bin` を探索します。ツリーの配置が違う場合は明示してください)。

```bash
LLVM_BIN=$COMET_KERNEL_TREE/prebuilts/clang/host/linux-x86/clang-r487747c/bin \
  tools/verify-kernel.sh $GOS_TREE/device/google/comet-kernels/6.1/grapheneos
```

### 4. OS をビルド

```bash
build/run-build-gos.sh build 16         # lunch comet-cur-user && m (フルビルド 50 分程度)
build/run-build-gos.sh otatools 16
build/run-build-gos.sh finalize 2026112700
# target_files と otatools を releases/<BN>/ へ置いてから
cp $GOS_TREE/out/target/product/comet/obj/PACKAGING/target_files_intermediates/comet-target_files.zip $GOS_TREE/releases/<BN>/
cp $GOS_TREE/releases/<前回のBN>/comet-otatools.zip $GOS_TREE/releases/<BN>/   # 変更が無ければ流用可
build/run-build-gos.sh release <BN>
# または、簡易版スクリプトでも releases/<BN>/ への配置は同じ手順が要る
# build/build-gos.sh <BN>
# cp /out/target/product/comet/obj/PACKAGING/target_files_intermediates/comet-target_files.zip /releases/<BN>/
# cp /releases/<前回のBN>/comet-otatools.zip /releases/<BN>/   # 変更が無ければ流用可
# build/release-gos.sh <BN>
```

`release` の成果物は `$GOS_TREE/releases/<BUILD_NUMBER>/release-comet-<BUILD_NUMBER>/` に出力されます。

- **ビルド番号は `out/soong/build_number.txt` から読まれます** (`BUILD_NUMBER` 環境変数は kati で廃止済み)。
  このファイルを変えないと fingerprint が変わらず、`2026112601`〜`2603` では全て `2026112200` のまま
  配布されていました。`build-gos.sh` は BN をこのファイルに書いてからビルドします。
- `generate-release.sh` の最後の `ssh-keygen -Y sign` は、鍵が `/dev/shm` に 0644 で置かれるため
  「UNPROTECTED PRIVATE KEY FILE」で失敗します (zip は全て生成済み)。手動で署名します:

  ```bash
  K=$(mktemp -d /dev/shm/gos-sign.XXXX); cp $GOS_TREE/keys/comet/id_ed25519* $K/; chmod 600 $K/id_ed25519
  ssh-keygen -Y sign -n "factory images" -f $K/id_ed25519 <release dir>/comet-install-<BN>.zip; rm -rf $K
  ```

### btrfs + 共有ユーザーの default ACL (詰まりどころ)

ホームディレクトリに `default:user:<別ユーザー>:rwx` の ACL があると、配下の全ファイルに継承します。
bwrap / bazel サンドボックス内ではその uid が unmapped になり、`cp -p` (toybox / coreutils 両方) の
`setxattr` が `Invalid argument` で失敗します (`microdroid` の staging, kleaf の `modules.order` など)。

```bash
getfacl ~ | grep default            # あれば
setfacl -R -k $GOS_TREE $COMET_KERNEL_TREE   # default ACL を除去 (out/ も含む。数分)
setfacl -R -x u:<別ユーザー> $GOS_TREE $COMET_KERNEL_TREE
```

`nixos-host/cp-wrapper.sh` は「preserving permissions」で失敗した場合のみフォールバックする
保険で、ACL そのものを消す方が確実です。

ビルド番号は端末に入っている物より新しい値を使ってください。OTA のダウングレード判定は `post-timestamp` と `ro.build.date.utc` の比較で、**同じ値なら通ります**が、古い値は拒否されます。

### 5. relocked 端末へ適用

```bash
adb reboot recovery
# 端末で「Apply update from ADB」を選ぶ
tools/sideload-ota.sh "$GOS_TREE/releases/<BN>/release-comet-<BN>/comet-ota_update-<BN>.zip"
tools/verify-ksu.sh
```

`verify-ksu.sh` で `vbstate=yellow locked=1` と `ksud debug info` の `late_load: false` を確認します。

`2026112604` (udmabuf panic 修正) を適用する場合:

```bash
Z=$GOS_TREE/releases/2026112604/release-comet-2026112604/comet-ota_update-2026112604.zip
# 端末が 2026112200 (2601〜2603 も同じ fingerprint) でも A/B OTA は pre-device のみ検証なのでそのまま通る
ANDROID_SERIAL=<serial> tools/sideload-ota.sh "$Z"
```

適用後の確認 (Ghostty panic が消えたか) は
[comet-gos-nixos-kernel/docs/udmabuf-panic-fix.md §6](https://github.com/kenh0u/comet-gos-nixos-kernel/blob/main/docs/udmabuf-panic-fix.md)
の手順。

### 4b. radio (modem) を更新しないリリースを生成する (no-radio)

本番機で現行の radio/baseband を維持したい場合は、`script/generate-release.sh` に `os-patches/script/generate-release.sh.diff` を適用し、`target_files.zip` から `modem`/`radio` と `version-baseband` 要件を除去してから `SKIP_RADIO=1` でリリースを生成します (OS フルビルドのやり直しは不要)。

```bash
git -C "$GOS_TREE/script" apply "$THIS_REPO/os-patches/script/generate-release.sh.diff"

mkdir -p "$GOS_TREE/releases/${BN}-noradio"
cp "$GOS_TREE/releases/$BN/comet-otatools.zip" "$GOS_TREE/releases/${BN}-noradio/"
build/strip-radio-target-files.sh \
  "$GOS_TREE/releases/$BN/comet-target_files.zip" \
  "$GOS_TREE/releases/${BN}-noradio/comet-target_files.zip"

SKIP_RADIO=1 build/release-gos.sh "${BN}-noradio"
tools/verify-noradio.sh "$GOS_TREE/releases/${BN}-noradio/release-comet-${BN}-noradio" "${BN}-noradio"
```

## 署名鍵

`$GOS_TREE/keys/comet/` に置く鍵一式は、このリポジトリには含まれません。自分で生成するか、バックアップから復元してください。

| 鍵 | 役割 |
|---|---|
| `avb.pem` / `avb_pkmd.bin` | vbmeta 署名 (`SHA256_RSA4096`) と、bootloader へ焼く公開鍵 |
| `releasekey.pk8/.x509.pem` | APK 署名 |
| `platform`, `shared`, `media`, `bluetooth`, `networkstack`, `nfc`, `sdk_sandbox`, `gmscompat_lib` | 各 APK/APEX の署名 |
| `id_ed25519(.pub)` | ビルド内で使用 |

**relocked 端末へ OTA を適用し続けるには、初回 flash 時と同じ鍵一式が必要です。** `avb.pem` が変わると bootloader の鍵と一致しなくなり、OTA は適用できず、unlock して `avb_pkmd.bin` を焼き直す以外の復旧経路がなくなります。

GrapheneOS は `keys/<device>/` の鍵を `script/generate-release.sh` が読みます。初回はツリーのルートで `script/generate-keys comet` で生成します。
パスワードは空 (`run-build-gos.sh release` は `export password=\"\"` を設定します) です。

## ライセンス

- このリポジトリのスクリプトと差分: GPL-2.0-only
- `ksud` バイナリ: KernelSU 由来。ライセンスは上流 KernelSU に準拠します。本リポジトリはバイナリを頒布しません。

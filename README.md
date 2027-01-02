# OnePlus 12 向け KazeSU カーネル（kazesu ブランチ）

このブランチは [WildKernels/OnePlus_KernelSU_SUSFS](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS) のフォークで、OnePlus 12（OP12、SM8650、pineapple）向けに [KazeSU](https://github.com/KazeSU/KazeSU) を組み込んだカーネルを GitHub Actions でビルドするための変更だけを持ちます。この節の後ろは WildKernels 本家の README で、変更していません。

## 構成と設計方針

| ブランチ | 役割 |
|---|---|
| `main` | WildKernels 本家（`upstream/main`）との同期専用。独自の変更は入れない |
| `kazesu` | KazeSU 対応と OnePlus 12 専用化の変更。リポジトリの既定ブランチ（定期実行のワークフローは既定ブランチでだけ動くため） |
| `status-page` | 定期実行のワークフローが状態を置くブランチ（`old_state.json`・`README.md` は Kernel Monitor、`op12_a16_state.json` は Auto Build） |

| ファイル | 変更 |
|---|---|
| `scripts/setup-kazesu.sh`（新規） | KazeSU の取得・組み込み（`setup`）、ビルド後の検証（`verify`）、ビルド情報の記録 |
| `.github/actions/build-kernel/action.yml` | `ksu_type == KAZESU` のときだけ動く「Add KazeSU」「Verify KazeSU」ステップを追加。サマリーのコミットリンクに KazeSU を追加。既存のステップは変更なし |
| `scripts/kazesu-release-notes.sh`（新規） | KazeSU ビルドのリリースノートを、成果物の ZIP と matrix から作る |
| `.github/workflows/build-kernel-release.yml` | 既定を KazeSU の `main` に変更。KazeSU の ref を解決。ビルド対象を OP12 に限定。`op12_model` 入力を追加。KazeSU では外部 SUSFS と usbadb_gate（KernelSU-Next 専用のパッチ）を無効化。KazeSU のときは、本家の `trigger-release` の代わりに `kazesu-release` ジョブを動かす。`op_model` に `OP12-A16`（A16 の `OP12` だけ）を追加 |
| `.github/workflows/op12-auto-build.yml`（新規） | 本家の自動取り込みと、更新があったときの自動ビルド（下の「自動取り込みと自動ビルド」） |
| `.github/workflows/oplus-kernel-monitor.yml` | Issue 通知のステップが失敗しても、状態の保存まで進むようにした（`continue-on-error`） |
| `README.md` | この節を先頭に追加 |

`configs/`・`manifests/`・カーネルソースの取得・ツールチェーン・ccache・AnyKernel3 は本家のものをそのまま使います。他機種の設定ファイルも削除していません。

### KazeSU の取得方法

- KazeSU はフォークせず、ビルドのたびに `https://github.com/KazeSU/KazeSU.git` から取得します。
- ワークフロー開始時に、指定した ref（ブランチ・タグ・コミット）を GitHub API で40桁のコミットハッシュに解決します。そのハッシュで checkout し、一致しなければ失敗します。
- 本家の `kernel/setup.sh` は使いません。setup.sh は GitHub 以外のサーバー（`git.zako.shirkneko.top`）から clone し、checkout に失敗しても既定ブランチのまま続行するためです。シンボリックリンクと `drivers/Makefile`・`drivers/Kconfig` への登録は、setup.sh と同じ形で `setup-kazesu.sh` が行います。
- KazeSU の `kernel/Kbuild` は、ビルド中に同じ外部サーバーへ curl してバージョンを決めます。`setup-kazesu.sh` はこの2行（`KSU_RELEASE_VER`・`RELEASE_COMMITS`）を、取得したコミットから計算した固定値に置き換えます。バージョンコードは Manager と同じ式（`30000 + rev-list --count HEAD + 996`）です。
- defconfig には `CONFIG_KSU=y` と `CONFIG_KSU_TRACEPOINT_HOOK=y` を追加します。OP12 の gki_defconfig には、tracepoint 方式に必要な `CONFIG_KPROBES=y` が元から入っています。

### SUSFS

KazeSU の SUSFS は、カーネルパッチではなく、実行時に読み込む LKM（`kernel/susfs/` の `susfs_guard_lkm.ko`）として実装されています。WildKernels が当てる外部 SUSFS パッチ（susfs4ksu の `50_add_susfs_in_*.patch`、`10_enable_susfs_for_ksu.patch`、KSUN 向けの修正パッチ）は KernelSU・KernelSU Next を前提にしていて、KazeSU との互換は確認できていません。このため KazeSU のビルドでは、設定ファイルの `susfs` を無視して外部 SUSFS を適用しません。SUSFS をカーネルに組み込む対応が要る場合は、このビルドとは分けて検討してください。

## 初回セットアップ

1. フォークの Actions タブで、ワークフローを有効にします。
2. ローカルに upstream を登録します（未登録の場合）。

   ```bash
   git remote add upstream https://github.com/WildKernels/OnePlus_KernelSU_SUSFS.git
   ```

3. `kazesu` ブランチを push します。
4. Settings → General → Default branch を `kazesu` にします。フォークを作った直後はワークフローが登録されていません（API の `actions/workflows` が 0 件で、`gh workflow run` が `HTTP 404 ... not found on the default branch` になります）が、これで登録されます。定期実行（Auto Build・Kernel Monitor・ToolChains Generator）も既定ブランチでだけ動くので、`kazesu` のままにしておきます。
5. 本家の自動取り込みを使うなら、Environment `sync`（Deployment branches は `kazesu` だけ）を作り、その Environment のシークレットとして `SYNC_TOKEN` を登録します（`gh secret set SYNC_TOKEN --env sync`）。Fine-grained token で、対象はこのリポジトリだけ、権限は Contents と Workflows の Read and write です。リポジトリのシークレットにしないのは、他のブランチや workflow から読めないようにするためです。`GITHUB_TOKEN` では `.github/workflows/` を変える push ができないため、取り込みの push だけこのトークンを使います。未登録なら取り込みのジョブが失敗し、ビルドの判定だけが動きます。
6. 初回のビルドでは `mirror_toolchains=true` を指定します。ビルドに使うツールチェーン（clang・build-tools・AnyKernel3）は、自分のリポジトリの Release `toolchain-cache` から取得する仕組みです。このミラーが無いと、ソースの取得で `Toolchain ... NOT FOUND in GitHub Release cache!` と出て失敗します。2回目以降は、manifest のツールチェーンが変わったときだけ指定すれば足ります。`mirror-toolchains.yml` は毎週日曜にも、既定ブランチで自動実行されます。

## GitHub Actions の実行方法

- UI: Actions →「Build and Release OnePlus Kernels」→「Run workflow」で、ブランチに `kazesu` を選びます。入力欄は選んだブランチのワークフローの内容で表示されます。
- CLI:

  ```bash
  gh workflow run build-kernel-release.yml -R TomeSq/OnePlus_KernelSU_SUSFS --ref kazesu \
    -f op_model=A16 -f op12_model=OP12 -f make_release=false
  ```

成果物は Artifacts に `AK3_OP12_<OS>_<カーネル版>_KAZESU_<バージョンコード>.zip` としてアップロードされます。ZIP には `Image` のほか、`kazesu_build_info.txt`（KazeSU のリポジトリ・コミット・バージョン・UAPI、manifest の各プロジェクトのコミット）と `OP12_<OS>.txt` が入ります。同じ内容はジョブサマリーにも出ます。

ビルドが成功すると、`kazesu-release` ジョブがリリースノートを作り、ジョブサマリーと Artifacts の `release_notes.md` に出します。`make_release=true` のときは、ZIP を添付したドラフトリリースも作ります。

- タグ名は `kazesu-<直近の KazeSU タグ>-<バージョンコード>-r<番号>` です（例: `kazesu-v1.0.1-35418-r1`）。同じ版で作り直すと番号が増えます。
- ドラフトなので公開されません。Releases で内容を確認してから Publish してください。タグは Publish したときに作られます。
- Manager の APK は添付しません。リリースノートには、KazeSU の Releases へのリンクだけを載せます。

## ビルドパラメーター

| 入力 | 既定値 | 説明 |
|---|---|---|
| `ksu_options` | `[{"type":"kazesu","hash":"main"}]` | `hash` には KazeSU のブランチ・タグ・コミットを指定します。`type` に `ksun`・`ksu` も指定できます（その場合は本家どおり SUSFS が入ります）。要素は1つだけにしてください（解決されるのは先頭の要素のハッシュだけ） |
| `op_model` | `A14+15+16` | Android バージョン、または `android14-6.1` のような GKI 版で絞り込みます。結果は OP12 の設定だけになります。`OP12-A16` は A16 の `OP12` だけです |
| `op12_model` | 空 | `OP12`・`OP12-6.1.118` などで、設定を1つに絞ります。空なら、`op_model` で選ばれた OP12 の設定をすべてビルドします |
| `make_release` | `false` | `true` にすると、ZIP とリリースノートを入れたドラフトリリースを作ります |
| `optimize_level`・`mlgo`・`clean_build`・`debug`・`mirror_toolchains`・`build_timestamp` | 本家と同じ | 本家と同じ意味です |
| `*_susfs_branch_or_commit` | 空 | KazeSU のビルドでは使いません |

現在の OP12 の設定は次のとおりです。

| model | OS | manifest |
|---|---|---|
| `OP12` | A14 | `oneplus_12_u.xml` |
| `OP12` | A15 | `oneplus_12_v.xml` |
| `OP12-6.1.75` | A15 | `oneplus_12_6.1.75_v.xml` |
| `OP12` | A16 | `oneplus_12_w.xml` |
| `OP12-6.1.118` | A16 | `oneplus_12_6.1.118_w.xml` |

ビルド対象は、`soc` が `pineapple` で、model が `OP12` か `OP12-<版>` の設定です。本家が OP12 の設定を追加したときも、この名前の付け方なら自動で対象になります。OP12r など他機種は対象になりません。

## KazeSU の更新を取り込む方法

- `hash` が `main` のままなら、ワークフローを再実行するだけで、その時点の main の最新コミットでビルドされます。
- 特定の版に固定したいときは、`hash` にタグ（例: `v1.0.1`）かコミットハッシュを指定します。
- 使われたコミットは、Build Plan（`main (<ハッシュ>)`）、ジョブサマリーの KazeSU 表、ZIP 内の `kazesu_build_info.txt` で確認できます。
- Manager は KazeSU の Releases にある `-release.apk` を使ってください。CI 版や debug 版は署名が違うため、カーネルに拒否されます。Manager とカーネルの互換の条件は UAPI バージョンが一致することです。`main` の UAPI が直近のリリースタグと違うと、Add KazeSU のステップが警告を出します。そのときは、対応する Manager がリリースされるのを待つか、`hash` にリリースタグを指定してください。
- KazeSU 側で Kbuild のバージョン計算や組み込み方法が変わると、Add KazeSU のステップが原因を示して止まります。その場合は `scripts/setup-kazesu.sh` を更新してください。

## 自動取り込みと自動ビルド

`op12-auto-build.yml`（Actions の「OnePlus 12 (A16) Auto Build」）が、12時間ごと（毎時30分。Kernel Monitor と status-page への push がぶつからないようずらす）と手動実行で、次の2つを行います。

1. 本家の取り込み（`sync-upstream` ジョブ）: 下の「手で同期する方法」と同じことをします。WildKernels の `main` まで `main` を fast-forward し、`main` を `kazesu` に merge して push します。`main` に独自のコミットがあるとき（fast-forward できないとき）は何も push せずに、merge がコンフリクトしたときは `kazesu` を変えずに失敗します（失敗すると GitHub から通知メールが届きます）。そのときは手で同期してください。
2. ビルドの判定（`check-and-build` ジョブ）: 取り込みが失敗しても動きます。次の値を status-page の `op12_a16_state.json` と比べ、どれかが変わっていれば `build-kernel-release.yml` を `kazesu` で `op_model=OP12-A16`・`make_release=true` として起動し、状態を更新します。
   - OnePlusOSS の `android_kernel_common_oneplus_sm8650` と `android_kernel_modules_and_devicetree_oneplus_sm8650` の、`oneplus/sm8650_b_16.0.0_oneplus12` の HEAD
   - KazeSU の `main` の HEAD
   - `kazesu` で、OP12 A16 のビルドに使うファイル（`.github/actions/`・`build-kernel-release.yml`・`scripts/`・`configs/a16/OP12.json`・`manifests/a16/oneplus_12_w.xml`）を最後に変えたコミット。他機種の設定や README だけの変更ではビルドしません

- 状態はビルドを起動した時点で更新します。ビルドが失敗しても再試行しないので、直した後は手でビルドを起動してください。
- 作られるのはドラフトリリースです。公開は手で行います。
- 新しい OS 版のブランチ（例: A17）や、`OP12` 以外の名前の設定は追いません。そのときは `OSS_BRANCH` と `op_model` の絞り込みを書き換えてください。

## WildKernels の upstream と手で同期する方法

自動取り込みが失敗したときに使います。

```bash
git fetch upstream
git switch main
git merge --ff-only upstream/main
git push origin main
git switch kazesu
git merge main
git push origin kazesu
```

`kazesu` は rebase ではなく merge で更新してください（force push が要らなくなります）。コンフリクトが起きやすいのは、`build-kernel-release.yml` の matrix 生成と `action.yml` の KSU 関連ステップの周辺です。

## OnePlusOSS のカーネル更新への追従

OP12 の manifest は、OnePlusOSS のカーネルをブランチ名で指しているので、同じブランチの更新はビルドのたびに最新が使われます（A16 の更新は Auto Build が検知してビルドします）。新しいブランチ・manifest・設定は、本家が `manifests/` と `configs/` を更新することで取り込まれ、自動取り込み（または手での同期）で `kazesu` に反映されます。新しい OP12 の設定が上の命名規則に沿っていれば、ワークフローの変更は不要です。

## ビルドエラーの調査方法

1. `gh run view <run-id> -R TomeSq/OnePlus_KernelSU_SUSFS --log-failed` で、失敗したステップのログを確認します。
2. 失敗したステップごとの見方は次のとおりです。
   - Build Kernel の中のソース取得で `Toolchain ... NOT FOUND in GitHub Release cache!` と出る: ツールチェーンのミラーがありません。`mirror_toolchains=true` で再実行してください。
   - `set-op-model`:
     - `Ref/Hash ... does not exist`: 指定した ref が KazeSU に存在しません。
     - `No config files found`: OP12 の絞り込みで設定が0件になりました。
   - Add KazeSU: エラーメッセージが原因を示します（Kbuild の行の一致数、外部サーバーの参照が残っている、checkout したコミットの不一致など）。
   - Build Kernel: `build.log` を確認します。ログには `-- KazeSU version: ...` の行も出ます。KazeSU の変更が原因と思われるときは、`hash` に前のコミットを指定して切り分けます。
   - Verify KazeSU: `NG` と表示された項目が、満たされなかった条件です。
3. 詳しい成果物が要るときは、`debug=true` で再実行します。

## 既知の制約と未検証事項

- 実機での動作（起動、root、Manager の認識）は未検証です。ビルドの成功は、実機で動くことを意味しません。
- 外部 SUSFS は無効です。KazeSU 内蔵の SUSFS（LKM）は、このビルドでは生成も同梱もしません。KazeSU Manager から利用できるかは未検証です。
- KPM は無効です（`CONFIG_KPM` は既定の n のまま）。
- KazeSU のリリースは、本家の `trigger-release`（SUSFS のバージョンでタグを付け、KSUN の Manager を添付する）を使いません。リリースノートの書式も本家とは別です。
- カーネルのバージョン文字列は、detached HEAD なので `v<タグ>-<短縮ハッシュ>@HEAD` になります。
- manifest のプロジェクトのうちブランチ指定のものは、Add KazeSU の時点で `ls-remote` したコミットを記録します。ソースを取得してからこの時点までにブランチが更新されると、記録がずれることがあります。
- KazeSU の preinit は、ビルド時に `usr/include` が無いと無効になります。有効になっているかは未確認です（`build.log` の `preinit disabled` で確認できます）。
- ジョブサマリーと Build statistics では、KazeSU のバージョンが `KSU` という見出しで表示されます（本家の表示ロジックのまま）。

---

<div align="center">

# 🔥 Wild Kernels for OnePlus (Oppo/Realme)

[![KernelSU-Next](https://img.shields.io/badge/KernelSU_Next-Supported-green)](https://kernelsu-next.github.io/webpage/)
[![KernelSU](https://img.shields.io/badge/KernelSU-Supported-green)](https://kernelsu.org/)
[![Wild KSU](https://img.shields.io/badge/Wild_KSU-Not%20Supported-cb2431)](https://github.com/WildKernels/Wild_KSU/)
[![SUSFS](https://img.shields.io/badge/SUSFS-Integrated-orange?logo=gitlab)](https://gitlab.com/simonpunk/susfs4ksu)
[![OnePlusOSS Tracking Status](https://img.shields.io/badge/OnePlusOSS--Tracker-active-green)](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS/blob/status-page/README.md)

</div>

---

## ⚠️ Disclaimer

Flashing this kernel will not void your warranty, but there is always a risk of bricking your device. Please make sure to:
- 💾 Back up your data
- 🧠 Understand the risks before proceeding

- I am **not responsible** for bricked devices, damaged hardware, or any issues that arise from using this kernel.

- **Please** do thorough research and fully understand the features added in this kernel before flashing it!

- By flashing this kernel, **YOU** are choosing to make these modifications. If something goes wrong, **do not blame me**!

<div align="center">
  
# **🚨 Proceed at your own risk!**

</div>

---

## 🔧 Available Kernels

<div align="center">

| Kernel | Repository | Status |
|--------|------------|--------|
| 🏗️ **GKI** | [GKI_KernelSU_SUSFS](https://github.com/WildKernels/GKI_KernelSU_SUSFS) | ✅ Active |
| 👑 **Sultan** | [Sultan_KernelSU_SUSFS](https://github.com/WildKernels/Sultan_KernelSU_SUSFS) | ✅ Active |
| 📱 **OnePlus/Oppo/Realme** | [OnePlus_KernelSU_SUSFS](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS) | ✅ Active |
| 📱 **Samsung** | [Samsung_KernelSU_SUSFS](https://github.com/WildKernels/Samsung_KernelSU_SUSFS) | ✅ Active |
</div>

---

## 🔗 Additional Resources

- 🩹 [Kernel Patches](https://github.com/WildKernels/kernel_patches)
- ⚡ [Kernel Flasher](https://github.com/fatalcoder524/KernelFlasher)

---

## 📱 Device Compatibility

- Please verify the device compatibility before flashing here: [Compatibility_Info](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS/blob/main/compatibility.md). 

---

## 📱 OnePlusOSS Repositories Tracking

- 📊 **Live Dashboard**: [OnePlus Repos Tracking & Changes](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS/blob/status-page/README.md)
- ⏱️ **Update Frequency**: Every 12 hours (Automated)
---

## ✨ Features

- 🔐 **KernelSU / KernelSU-Next**: A root solution for Android GKI devices that works in kernel mode and grants root permission to userspace applications directly in kernel space
- 🔥 **WildKSU Manager Support**: Support for the Root Manager developed by our team with lots of customisations
- 🥷 **SUSFS**: An addon root hiding kernel patches and userspace module for KernelSU
- 🛡️ **BBG**: LSM-based Baseband Guard security to protect critical device partitions. abl/efisp can be added to whitelist for efisp exploit devices
- 🛠️ **HMBIRD SCX**: Scheduler extensions for SM8735/SM8750/MT6991 devices
- 🖧 **BBRv1**: Improved TCP congestion control
- 🖧 **BBRv3**: Improved TCP congestion control
- 🚦 **CAKE and PIE qdisc Support**: Better Net Schedulers
- ✅ **LTO**: Link Time Optimisation enabled
- ✅ **MGLO** - Machine Learning-Guided Optimization to generate better optimisated images
- 🚀 **Optimisation patches**: Memory, I/O, CPU scheduler, network and other general tunings
- 🌐 **TTL Target Support**: Network packet manipulation
- 🧱 **IP Set & IPv6 NAT Support**: Advanced firewall capabilities and IPv6 NAT Support
- ⚡️ **TMPFS XATTR / POSIX ACL**: Extended TMPFS support for meta modules and Mountify
- </> **Unicode Bypass Fix**: Prevent path traversal and other detections using non-printable Unicode codepoints
- 🖥️ **Droidspaces Support**: Support Portable Linux containers to run full Linux environments
- 🔃 **NTSync**: Provide high-performance, low-latency synchronization primitives compatible with the Windows NT kernel API
- 🔌 **Faster SDP charging**: Allow 900mA instead of 500mA for (SDP) USB data ports. (Host data port must support 900ma[USB 3.0 ports])
- 🔌 **Oplus PLC (Bypass Charging) Support**: Enables plc_support dt only. Requires the [oplus_bypass_charging module](https://github.com/fatalcoder524/oplus_bypass_charging/releases/) for the settings options to control it. [5.10/5.15 kernels only]
- ♆♆ **USB-ADB Gating**: Control adb state based on USB connection state
- 🧭 **ADIOS I/O Scheduler (v4.0.0-rc1)**: Adaptive I/O scheduler for lower latency under storage load (default elevator; not available on 6.1.57/6.1.75 kernels)
- 🧰 **USB Arsenal Support**: Turn your phone into a USB mass-storage/CD-ROM device, NCM/RNDIS network gadget with NAT tethering, and HID keyboard/mouse (requires the [USB Arsenal](https://github.com/ravindu644/USB-Arsenal) app)

---

## 📋 Installation Instructions

For GKI installation, please follow the official guide:

📖 **[KernelSU Installation Guide](https://kernelsu.org/guide/installation.html)**

You can also find Installation instructions in the release notes.

---

## 🌟 Special Thanks

**These amazing people help make this project possible! ❤️**

<div align="center">


| 🔧 **Project** | 👨‍💻 **Developer** | 🔗 **Link** |
|:---------------:|:----------------:|:-----------:|
| **KernelSU** | tiann | [![GitHub](https://img.shields.io/badge/GitHub-tiann-blue?style=flat-square&logo=github)](https://github.com/tiann/KernelSU) |
| **KernelSU-Next** | rifsxd | [![GitHub](https://img.shields.io/badge/GitHub-rifsxd-blue?style=flat-square&logo=github)](https://github.com/KernelSU-Next/KernelSU-Next) |
| **Magic-KSU** | 5ec1cff | [![GitHub](https://img.shields.io/badge/GitHub-5ec1cff-blue?style=flat-square&logo=github)](https://github.com/5ec1cff/KernelSU) |
| **SUSFS** | simonpunk | [![GitLab](https://img.shields.io/badge/GitLab-simonpunk-orange?style=flat-square&logo=gitlab)](https://gitlab.com/simonpunk/susfs4ksu.git) |
| **SUSFS Module** | sidex15 | [![GitHub](https://img.shields.io/badge/GitHub-sidex15-blue?style=flat-square&logo=github)](https://github.com/sidex15) |
| **Sultan Kernels** | kerneltoast | [![GitHub](https://img.shields.io/badge/GitHub-kerneltoast-blue?style=flat-square&logo=github)](https://github.com/kerneltoast) |
| **Baseband Guard** | vc-teahouse | [![GitHub](https://img.shields.io/badge/GitHub-vc--teahouse-blue?style=flat-square&logo=github)](https://github.com/vc-teahouse/Baseband-guard.git) |
| **Droidspaces**<br/>**USB Arsenal** | ravindu644 | [![GitHub](https://img.shields.io/badge/GitHub-ravindu644-blue?style=flat-square&logo=github)](https://github.com/ravindu644/Droidspaces-OSS.git)<br/>[![GitHub](https://img.shields.io/badge/GitHub-ravindu644-blue?style=flat-square&logo=github)](https://github.com/ravindu644/USB-Arsenal) |
| **ADIOS** | firelzrd | [![GitHub](https://img.shields.io/badge/GitHub-firelzrd-blue?style=flat-square&logo=github)](https://github.com/firelzrd/adios) |

</div>

*If you have contributed and are not listed here, please remind me!* 🙏

---

## 💬 Support

If you encounter any issues or need help, feel free to:
- 🐛 Open an issue in this repository
- 💬 Reach out to me directly

---

## 📱 Connect With Us

<div align="center">
  
[![Telegram](https://img.shields.io/badge/Telegram-fatalcoder524-blue?logo=telegram)](https://t.me/anonymous_yolo)
[![Telegram Group](https://img.shields.io/badge/Telegram-WildKernels-blue?logo=telegram)](https://t.me/WildKernelsTG)

</div>

---

## 💝 Donations

Any and all donations are appreciated!

PayPal: [paypal.me/fatalcoder524](https://paypal.me/fatalcoder524)

DM on Telegram for UPI donations!


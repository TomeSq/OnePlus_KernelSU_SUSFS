#!/usr/bin/env bash
# KazeSU ビルドのリリースノート（Markdown）を標準出力に出す。
#
#   kazesu-release-notes.sh <AK3 ZIP のあるディレクトリ> <matrix.json>
#
# 環境変数（任意）:
#   RELEASE_TAG   付けるタグ。あれば ZIP のダウンロードリンクを出す
#   REPO          owner/name（ダウンロードリンク用）
#   KSU_REF       ksu_options で指定した ref（例: main）
#   RUN_URL       ワークフロー実行の URL
#   OPTIMIZE_LEVEL / MLGO / CLEAN_BUILD  ビルド設定の表示用
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 <zip_dir> <matrix.json>" >&2; exit 1; }
ZIP_DIR=$1
MATRIX=$2

mapfile -t zips < <(find "$ZIP_DIR" -maxdepth 1 -type f -name 'AK3_*_KAZESU_*.zip' | sort)
[ ${#zips[@]} -gt 0 ] || { echo "AK3_*_KAZESU_*.zip が $ZIP_DIR に無い" >&2; exit 1; }

info() { # $1: zip, $2: key
  unzip -p "$1" kazesu_build_info.txt | sed -n "s/^$2=//p" | head -n1
}

first=${zips[0]}
commit=$(info "$first" kazesu_commit)
version_code=$(info "$first" kazesu_version_code)
version_full=$(info "$first" kazesu_version_full)
nearest_tag=$(info "$first" kazesu_nearest_tag)
uapi=$(info "$first" kazesu_uapi_version)
tag_uapi=$(info "$first" kazesu_nearest_tag_uapi_version)
[ -n "$commit" ] || { echo "$first に kazesu_build_info.txt が無い" >&2; exit 1; }

features() { # $1: model, $2: os_version
  jq -r --arg m "$1" --arg o "$2" '
    [ .[] | select(.model == $m and .os_version == $o) ][0] // {} |
    [ (select(.hmbird)   | "HMBIRD SCX"),
      (select(.bbg)      | "BBG"),
      (select(.bbr)      | "BBR"),
      (select(.bbr3)     | "BBRv3"),
      (select(.ttl)      | "TTL"),
      (select(.ip_set)   | "IP_SET & IPv6 NAT"),
      (select(.unicode)  | "Unicode Fix"),
      (select(.ds)       | "Droidspaces"),
      (select(.ntsync)   | "NTSync"),
      (select(.sdp900ma) | "Faster SDP Charging") ] | join(", ")' "$MATRIX"
}

cat <<EOF
# OnePlus 12 カーネル（KazeSU ${version_full}）

> **ビルド日時:** $(date -u '+%Y-%m-%d %H:%M:%S UTC')
> **ワークフロー:** ${RUN_URL:-不明}

> [!WARNING]
> ビルドの成功は確認していますが、実機での動作は確認していません。導入する前に、現在の boot イメージを必ずバックアップしてください。

## 📦 カーネル

| ZIP | OS | カーネル | 機能 |
|---|---|---|---|
EOF

for z in "${zips[@]}"; do
  name=$(basename "$z")
  # 1行目: <android>-<kernel>、2行目: OS バージョン
  meta=$(unzip -p "$z" 'OP12*.txt')
  kernel=$(sed -n 1p <<<"$meta")
  os=$(sed -n 2p <<<"$meta")
  # ZIP 名の model 部分（OP12-6.1.118 は OP12 に短縮されている）から matrix の model を探す
  model=$(jq -r --arg o "$os" --arg k "${kernel#*-}" '
    ([ .[] | select(.os_version == $o and .model == ("OP12-" + $k)) ][0].model) //
    ([ .[] | select(.os_version == $o and .model == "OP12") ][0].model) // "OP12"' "$MATRIX")
  if [ -n "${RELEASE_TAG:-}" ] && [ -n "${REPO:-}" ]; then
    link="[\`$name\`](https://github.com/$REPO/releases/download/$RELEASE_TAG/$name)"
  else
    link="\`$name\`"
  fi
  echo "| $link | Android ${os#A} | $kernel | $(features "$model" "$os") |"
done

cat <<EOF

## 🔧 ビルド構成

| 項目 | 値 |
|---|---|
| **KazeSU** | \`${KSU_REF:-?}\` → [\`${commit:0:12}\`](https://github.com/KazeSU/KazeSU/commit/$commit) |
| **KazeSU バージョン** | \`$version_full\`（バージョンコード \`$version_code\`） |
| **KazeSU UAPI** | \`$uapi\`（直近のタグ \`$nearest_tag\` は \`$tag_uapi\`） |
| **外部 SUSFS** | 無効 |
| **最適化** | \`${OPTIMIZE_LEVEL:-?}\` |
| **MLGO** | \`${MLGO:-?}\` |
| **クリーンビルド** | \`${CLEAN_BUILD:-?}\` |

<details>
<summary>カーネルソースのリビジョン</summary>

EOF

for z in "${zips[@]}"; do
  echo "**$(basename "$z")**"
  echo
  echo '```'
  unzip -p "$z" kazesu_build_info.txt | sed -n '/^# kernel source/,$p' | tail -n +2
  echo '```'
  echo
done

cat <<EOF
</details>

## 📱 Manager

- **KazeSU Manager**: [KazeSU Releases](https://github.com/KazeSU/KazeSU/releases)
  - ファイル名が \`-release.apk\` で終わるものを使ってください。CI 版や debug 版は署名が違うため、カーネルに拒否されます。
  - Manager とカーネルの UAPI バージョンが一致している必要があります（このカーネルは \`$uapi\`）。

## 🛡️ SUSFS について

- WildKernels の外部 SUSFS パッチ（susfs4ksu）は適用していません。KernelSU・KernelSU Next 向けのパッチで、KazeSU との互換を確認できていないためです。
- KazeSU の内蔵 SUSFS は LKM（\`susfs_guard_lkm.ko\`）として実装されており、この ZIP には含まれていません。

## 📥 導入手順

### 前提
- ブートローダーがアンロックされていること。
- 現在の boot イメージをバックアップしていること。
- Magisk・KernelSU・APatch などで root 化されていること（Kernel Flasher を使う場合）。

### Kernel Flasher で導入する
1. 端末の OS バージョンとカーネルバージョンに合う ZIP を選びます。
2. 別の root 方式を使っていた場合は、先に片付けます。
   - **Magisk**: ZIP を書き込んだ後に、完全にアンインストールします。
   - **KernelSU LKM**（boot・init_boot・vendor_boot にパッチを当てた場合）: パッチを当てたイメージを純正に戻します。
   - **APatch**: ZIP を書き込んだ後に、\`/data/adb\` の中身を削除します。
3. [Kernel Flasher](https://github.com/fatalcoder524/KernelFlasher/releases) で、ZIP を現在のスロットに書き込みます。
4. KazeSU Manager（\`-release.apk\`）をインストールします。
5. 再起動します。

## 🙏 クレジット

- [KazeSU](https://github.com/KazeSU/KazeSU): root ソリューション
- [WildKernels](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS): ビルド環境
- OnePlus: カーネルソース
EOF

#!/usr/bin/env bash
# KazeSU をカーネルツリーへ組み込む / 組み込み結果を検証する。
#
#   setup-kazesu.sh setup  <kernel_platform_dir> <40桁のコミットハッシュ>
#   setup-kazesu.sh verify <kernel_platform_dir> <40桁のコミットハッシュ>
#
# 本家 kernel/setup.sh は使わない。setup.sh は GitHub 以外のサーバー
# (git.zako.shirkneko.top) から clone し、checkout に失敗しても既定ブランチで
# 続行するため、指定したコミットでビルドされる保証が無い。
# 下の setup はそのうちシンボリックリンクと Makefile/Kconfig の登録だけを同じ形で行う。
#
# GitHub Actions 上では GITHUB_ENV / GITHUB_STEP_SUMMARY と、action が設定する
# COMMON_KERNEL_FOLDER・ARTIFACTS_FOLDER・AK3_FOLDER・CONFIG_FOLDER・OP_MODEL・OP_OS_VERSION を使う。
set -euo pipefail

KAZESU_REPO="https://github.com/KazeSU/KazeSU.git"

die() { echo "::error::$*" >&2; exit 1; }

[ $# -eq 3 ] || die "usage: $0 setup|verify <kernel_platform_dir> <commit_sha>"
MODE=$1
KP=$(realpath "$2")
SHA=$3
[[ "$SHA" =~ ^[0-9a-f]{40}$ ]] || die "KazeSU のコミットは解決済みの40桁ハッシュで渡す (got: '$SHA')"

KSU_DIR="$KP/KernelSU"
DRIVER_DIR="$KP/common/drivers"
KBUILD="$KSU_DIR/kernel/Kbuild"

# Kbuild の `NAME := value` から value を取る（無ければ失敗）
kbuild_var() {
  local v
  v=$(sed -n "s/^$1[[:space:]]*:=[[:space:]]*\([0-9]*\)[[:space:]]*$/\1/p" "$KBUILD")
  [ -n "$v" ] || die "Kbuild に $1 が見つからない。KazeSU 側のバージョン計算が変わった可能性がある"
  echo "$v"
}

# 1行だけ一致する Kbuild の行を置き換える（一致数が1でなければ失敗）
kbuild_pin() {
  local pattern=$1 replacement=$2 n
  n=$(grep -c "$pattern" "$KBUILD" || true)
  [ "$n" = 1 ] || die "Kbuild で '$pattern' の一致が $n 件（1件のはず）。KazeSU 側の Kbuild が変わった可能性がある"
  sed -i "s|$pattern.*|$replacement|" "$KBUILD"
}

uapi_version() { # $1: git rev
  git -C "$KSU_DIR" show "$1:uapi/supercall.h" 2>/dev/null \
    | sed -n 's/.*KERNEL_SU_UAPI_VERSION[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p'
}

setup() {
  [ -d "$DRIVER_DIR" ] || die "$DRIVER_DIR が無い"
  [ ! -e "$KSU_DIR" ] || die "$KSU_DIR が既に存在する（別の KernelSU が入っている可能性）"
  [ ! -e "$DRIVER_DIR/kernelsu" ] || die "$DRIVER_DIR/kernelsu が既に存在する"

  echo "Cloning $KAZESU_REPO @ $SHA"
  # blob:none でも履歴は全て取れるので rev-list --count / describe は正しく動く（shallow にしない）
  git clone --filter=blob:none --no-checkout "$KAZESU_REPO" "$KSU_DIR"
  git -C "$KSU_DIR" checkout --detach "$SHA"
  [ "$(git -C "$KSU_DIR" rev-parse HEAD)" = "$SHA" ] || die "checkout したコミットが $SHA と一致しない"

  # バージョンを Manager と同じ式（VERSION_BASE + rev-list --count HEAD + VERSION_OFFSET）で確定し、
  # Kbuild がビルド中に外部サーバーへ問い合わせる2行を固定値に置き換える
  local count base offset tag ksu_version uapi tag_uapi
  count=$(git -C "$KSU_DIR" rev-list --count HEAD)
  base=$(kbuild_var VERSION_BASE)
  offset=$(kbuild_var VERSION_OFFSET)
  ksu_version=$((base + count + offset))
  tag=$(git -C "$KSU_DIR" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)
  kbuild_pin '^KSU_RELEASE_VER[[:space:]]*:=' "KSU_RELEASE_VER  := ${tag#v}"
  kbuild_pin '^RELEASE_COMMITS[[:space:]]*:=' "RELEASE_COMMITS  := $count"
  if grep -n 'RELEASE_API_BASE)' "$KBUILD"; then
    die "Kbuild がまだ RELEASE_API_BASE（外部サーバー）を参照している"
  fi

  # kernel/setup.sh の setup_kernelsu と同じ登録
  ln -sfn "$(realpath --relative-to="$DRIVER_DIR" "$KSU_DIR/kernel")" "$DRIVER_DIR/kernelsu"
  grep -q "kernelsu" "$DRIVER_DIR/Makefile" || printf "\nobj-\$(CONFIG_KSU) += kernelsu/\n" >> "$DRIVER_DIR/Makefile"
  grep -q 'source "drivers/kernelsu/Kconfig"' "$DRIVER_DIR/Kconfig" || sed -i '/endmenu/i\source "drivers/kernelsu/Kconfig"' "$DRIVER_DIR/Kconfig"

  # GKI 2.0 では tracepoint 方式（Kconfig の既定、CONFIG_KPROBES が要る）。明示しておき verify で確かめる
  printf 'CONFIG_KSU=y\nCONFIG_KSU_TRACEPOINT_HOOK=y\n' >> "$KP/common/arch/arm64/configs/gki_defconfig"

  uapi=$(uapi_version HEAD)
  tag_uapi=$( [ -n "$tag" ] && uapi_version "$tag" || true)
  if [ -z "$uapi" ]; then
    echo "::warning::KazeSU の UAPI バージョンを読み取れなかった（Manager との互換を確認できない）"
  elif [ -n "$tag_uapi" ] && [ "$uapi" != "$tag_uapi" ]; then
    echo "::warning::KazeSU の UAPI バージョンがリリースタグ $tag ($tag_uapi) と異なる ($uapi)。リリース版 Manager が対応しない可能性がある"
  fi

  local full="v${tag#v}-${SHA:0:8}"
  if [ -n "${GITHUB_ENV:-}" ]; then
    {
      echo "KSUVER=$ksu_version"
      echo "KSU_COMMIT_SHA=$SHA"
      echo "KAZESU_VERSION_FULL=$full"
      echo "NEED_HOOKS=false"
    } >> "$GITHUB_ENV"
  fi
  if [ -n "${ARTIFACTS_FOLDER:-}" ]; then
    printf 'KAZESU\n%s\n' "$ksu_version" >> "${ARTIFACTS_FOLDER}/${OP_MODEL}_${OP_OS_VERSION}.txt"
  fi

  local info="${AK3_FOLDER:-$KP}/kazesu_build_info.txt"
  {
    echo "kazesu_repo=$KAZESU_REPO"
    echo "kazesu_commit=$SHA"
    echo "kazesu_version_code=$ksu_version"
    echo "kazesu_version_full=$full"
    echo "kazesu_nearest_tag=${tag:-none}"
    echo "kazesu_uapi_version=${uapi:-unknown}"
    echo "kazesu_nearest_tag_uapi_version=${tag_uapi:-unknown}"
    echo "external_susfs=disabled"
    echo "# kernel source (manifest projects; branch revisions resolved by ls-remote at build time)"
    manifest_revisions
  } > "$info"
  echo "--- $info"; cat "$info"

  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo "### KazeSU"
      echo "| Item | Value |"
      echo "|---|---|"
      echo "| Commit | [\`${SHA:0:8}\`](https://github.com/KazeSU/KazeSU/commit/$SHA) |"
      echo "| Version code | $ksu_version |"
      echo "| Version | $full |"
      echo "| UAPI | ${uapi:-unknown} (tag ${tag:-none}: ${tag_uapi:-unknown}) |"
      echo "| External SUSFS | disabled |"
    } >> "$GITHUB_STEP_SUMMARY"
  fi
  echo "✅ KazeSU added (commit ${SHA:0:8}, version $ksu_version)"
}

# manifest.xml の各 project について「path url revision commit」を出す
manifest_revisions() {
  local manifest="${CONFIG_FOLDER:-$KP/..}/manifest.xml"
  [ -f "$manifest" ] || { echo "manifest=not found"; return; }
  echo "manifest=${OP_MANIFEST:-$manifest}"
  python3 - "$manifest" <<'PY' | while read -r path url rev; do
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
remotes = {r.get('name'): r.get('fetch').rstrip('/') for r in root.findall('remote')}
d = root.find('default')
for p in root.findall('project'):
    remote = p.get('remote', d.get('remote') if d is not None else None)
    rev = p.get('revision', d.get('revision') if d is not None else None)
    print(p.get('path', p.get('name')), f"{remotes[remote]}/{p.get('name')}", rev)
PY
    if [[ "$rev" =~ ^[0-9a-f]{40}$ ]]; then
      echo "$path $url $rev $rev"
    else
      echo "$path $url $rev $(git ls-remote "$url" "refs/heads/$rev" 2>/dev/null | cut -f1 | head -n1 || true)"
    fi
  done
}

verify() {
  local cfg="$KP/common/out/.config" fail=0
  [ -f "$cfg" ] || die "$cfg が無い"
  check() { if eval "$2"; then echo "  OK  $1"; else echo "::error::NG  $1"; fail=1; fi; }

  check "CONFIG_KSU=y"                       "grep -qx 'CONFIG_KSU=y' '$cfg'"
  check "CONFIG_KSU_TRACEPOINT_HOOK=y"       "grep -qx 'CONFIG_KSU_TRACEPOINT_HOOK=y' '$cfg'"
  check "CONFIG_KPROBES=y"                   "grep -qx 'CONFIG_KPROBES=y' '$cfg'"
  check "外部 SUSFS (CONFIG_KSU_SUSFS) が無い" "! grep -q '^CONFIG_KSU_SUSFS=y' '$cfg'"
  check "susfs.h がカーネルに入っていない"     "[ ! -e '$KP/common/include/linux/susfs.h' ]"
  check "KernelSU-Next が無い"                "[ ! -e '$KP/KernelSU-Next' ]"
  check "drivers/kernelsu -> KernelSU/kernel" "[ \"\$(realpath '$DRIVER_DIR/kernelsu')\" = \"\$(realpath '$KSU_DIR/kernel')\" ]"
  check "KazeSU の取得元が $KAZESU_REPO"     "[ \"\$(git -C '$KSU_DIR' remote get-url origin)\" = '$KAZESU_REPO' ]"
  check "KazeSU の HEAD が $SHA"              "[ \"\$(git -C '$KSU_DIR' rev-parse HEAD)\" = '$SHA' ]"
  # 組み込み（obj-y）の複合オブジェクトは kernelsu.o にまとめられず、各 .o が built-in.a に入る
  check "KazeSU が組み込みでビルドされた"     "[ -f '$KP/common/out/drivers/kernelsu/built-in.a' ] && [ -f '$KP/common/out/drivers/kernelsu/core/init.o' ]"

  [ "$fail" = 0 ] || die "KazeSU の組み込み検証に失敗"
  echo "✅ KazeSU verification passed"
}

case "$MODE" in
  setup) setup ;;
  verify) verify ;;
  *) die "unknown mode: $MODE" ;;
esac

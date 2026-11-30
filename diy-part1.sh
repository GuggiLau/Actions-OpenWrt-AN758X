#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

readonly PKG_DIR="$(pwd)/package/custom"
readonly PKGINFO="tmp/.packageinfo"

log() { echo "[$(date '+%H:%M:%S')] $*"; }
die() { echo "::error::$*" >&2; exit 1; }

clone_repo() {
  local url="$1" dir="$2" br="${3:-}"
  rm -rf "$dir"
  local args=(git clone --depth=1)
  [ -n "$br" ] && args+=(-b "$br")
  args+=("$url" "$dir")
  for i in 1 2 3; do
    "${args[@]}" && return 0
    sleep $((i * 5))
  done
  die "克隆失败: $url"
}

mkdir -p "$PKG_DIR"

# 1. Airoha NPU 状态页（步骤 9 强校验，必留）
log "拉取 luci-app-airoha-npu"
clone_repo "https://github.com/luanmuc/luci-app-airoha-npu" "$PKG_DIR/luci-app-airoha-npu" "main"

# 2. 集成 luci-app-daeuniverse（替换 feeds 内旧版）
log "拉取 luci-app-daeuniverse"
rm -rf feeds/luci/applications/luci-app-dae feeds/luci/applications/luci-app-honk
SRC="$PKG_DIR/.daeuniverse-src"
clone_repo "https://github.com/QiuSimons/luci-app-daeuniverse.git" "$SRC"

for sub in "$SRC"/*/; do
  sub="${sub%/}"
  name="$(basename "$sub")"
  case "$name" in .*) continue ;; esac
  [ -f "$sub/Makefile" ] || continue
  rm -rf "$PKG_DIR/$name"
  mv "$sub" "$PKG_DIR/$name"
  log "提升子包: $name"
done
rm -rf "$SRC"

# 3. 预放 honk-core.bin（跳过 zig/rust 源码编译，极大提速）
HONK_OUT="$PKG_DIR/honk/files/honk-core.bin"
if [ ! -s "$HONK_OUT" ]; then
  log "预放 honk-core.bin"
  curl -fsSL --retry 3 -o /tmp/honk-core.tar.gz \
    "https://github.com/daeuniverse/honk/releases/download/v0.1.0-beta.2/honk-core-v0.1.0-beta.2-aarch64-unknown-linux-musl-stock-native-api.tar.gz"
  echo "bef60542db1d29fa87ad3b5300d0960a1bd173b7ba1121b423b27985a202eb2c  /tmp/honk-core.tar.gz" | sha256sum -c -
  rm -rf /tmp/honkpkg && mkdir -p /tmp/honkpkg
  tar -xzf /tmp/honk-core.tar.gz -C /tmp/honkpkg
  core="$(find /tmp/honkpkg -type f -name honk-core -print -quit)"
  [ -n "$core" ] || die "未找到 honk-core"
  mkdir -p "$(dirname "$HONK_OUT")"
  cp "$core" "$HONK_OUT"
fi

# 4. 修正 Makefile 中大写 SKIP 哈希占位
for dir in "$PKG_DIR/luci-app-daeuniverse" "$PKG_DIR/honk" "$PKG_DIR/dae"; do
  [ -d "$dir" ] || continue
  find "$dir" -type f -name Makefile -exec \
    sed -i -E 's/^([[:space:]]*PKG_(HASH|MIRROR_HASH)[[:space:]]*:?=[[:space:]]*)SKIP[[:space:]]*$/\1skip/' {} +
done

# 5. 重建并校验包索引
rm -f tmp/.packageinfo tmp/.targetinfo tmp/info/.scan-packageinfo.stamp tmp/info/.scan-targetinfo.stamp tmp/.config-package.in tmp/.config-target.in
make -s prepare-tmpinfo OPENWRT_BUILD= 2>&1 | tail -5 || true
[ -s "$PKGINFO" ] || die "$PKGINFO 为空"

for pkg in luci-app-airoha-npu luci-app-daeuniverse honk; do
  grep -qx "Package: $pkg" "$PKGINFO" || die "必装包 $pkg 未进入索引"
done
log "✅ diy-part1.sh 精简执行完毕"

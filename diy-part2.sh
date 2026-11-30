#!/usr/bin/env bash
set -euo pipefail

LAN_IP="${LAN_IP:-192.168.10.1}"
LAN_HOSTNAME="${LAN_HOSTNAME:-PonWrt}"
FW_AUTHOR="${FW_AUTHOR:-ztb}"
FW_BUILD_TIME="${FW_BUILD_TIME:-$(TZ="${TZ:-Asia/Shanghai}" date '+%Y-%m-%d %H:%M')}"
FW_DESC_SUFFIX="${FW_DESC_SUFFIX:-· ${FW_AUTHOR} · ${FW_BUILD_TIME}}"

# 1. 默认 LAN IP (192.168.10.1) / 主机名 / 中国时区
CFG="package/base-files/files/bin/config_generate"
if [ -f "$CFG" ]; then
  LAN_IP="$LAN_IP" LAN_HOSTNAME="$LAN_HOSTNAME" python3 - "$CFG" <<'PY'
import os, re, sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
for pattern, repl, label in [
    (r'lan\) ipad=\$\{ipaddr:-"192\.168\.1\.1"\} ;;',
     'lan) ipad=${ipaddr:-"' + os.environ["LAN_IP"] + '"} ;;', "lan ip"),
    (r"(set system\.@system\[-?\d+\]\.hostname=)'[^']*'",
     r"\g<1>'" + os.environ["LAN_HOSTNAME"] + "'", "hostname"),
    (r"(set system\.@system\[-?\d+\]\.timezone=)'[^']*'",
     r"\g<1>'CST-8'", "timezone"),
    (r"(set system\.@system\[-?\d+\]\.zonename=)'[^']*'",
     r"\g<1>'Asia/Shanghai'", "zonename"),
]:
    s, n = re.subn(pattern, repl, s, count=1)
    if n != 1:
        raise SystemExit(f"ERROR: config_generate patch failed: {label}")
open(p, "w", encoding="utf-8").write(s)
PY
fi

# 2. 强制中国时区兜底
mkdir -p files/etc/uci-defaults files/etc/sysctl.d
cat > files/etc/uci-defaults/99-timezone-cn <<'EOF'
#!/bin/sh
[ -s /etc/config/system ] || exit 0
uci -q set system.@system[0].zonename='Asia/Shanghai'
uci -q set system.@system[0].timezone='CST-8'
uci -q commit system
exit 0
EOF
chmod +x files/etc/uci-defaults/99-timezone-cn

# 3. 1G 内存专属 sysctl 调优（优先级 99，覆盖仓库内原有的 512M 限制）
cat > files/etc/sysctl.d/99-zn504-1g-ram.conf <<'EOF'
net.netfilter.nf_conntrack_max=65536
net.core.rmem_max=16777216
net.core.wmem_max=16777216
net.ipv4.tcp_rmem=4096 87380 16777216
net.ipv4.tcp_wmem=4096 65536 16777216
vm.min_free_kbytes=32768
EOF

# 4. 固件版本后缀
VER_CODE="$(sed -n 's/^CONFIG_VERSION_CODE="\(.*\)"$/\1/p' .config 2>/dev/null || true)"
DESC_BODY="$( [ -n "$VER_CODE" ] && echo '%D %V %C' || echo '%D %V' )"
export FW_DESC_LINE="DISTRIB_DESCRIPTION='${DESC_BODY} ${FW_DESC_SUFFIX}'"
export OSREL_LINE="OPENWRT_RELEASE=\"${DESC_BODY} ${FW_DESC_SUFFIX}\""
[ -f package/base-files/files/etc/openwrt_release ] && perl -i -pe 's/^DISTRIB_DESCRIPTION=.*/$ENV{FW_DESC_LINE}/' package/base-files/files/etc/openwrt_release
[ -f package/base-files/files/usr/lib/os-release ] && perl -i -pe 's/^OPENWRT_RELEASE=.*/$ENV{OSREL_LINE}/' package/base-files/files/usr/lib/os-release

# 5. 精简必备工具包（honk 依赖的 eBPF/nft-queue/geoip 已由 workflow 步骤 8.6 自动注入）
if [ -f .config ]; then
  cat >> .config <<'EOF'
CONFIG_PACKAGE_zoneinfo-asia=y
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_htop=y
CONFIG_PACKAGE_kmod-sched-cake=y
CONFIG_PACKAGE_kmod-dummy=y
# 如需在光猫跑 IPTV 组播转单播，取消下面三行注释：
# CONFIG_PACKAGE_rtp2httpd=y
# CONFIG_PACKAGE_luci-app-rtp2httpd=y
# CONFIG_PACKAGE_luci-i18n-rtp2httpd-zh-cn=y
EOF
fi

# 6. 默认主题设为 Argon（如仓库未启用 Argon，删掉下面这行即可保留默认 Bootstrap）
sed -i 's/+luci-theme-bootstrap/+luci-theme-argon/g; s/default Bootstrap theme/Argon theme/g' feeds/luci/collections/luci-light/Makefile

echo "✅ diy-part2.sh 精简执行完毕 (LAN=${LAN_IP})"

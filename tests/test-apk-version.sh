#!/usr/bin/env bash
# apk 版本号改写脚本自检：格式、幂等性、实际 make 展开结果。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/openwrt/include"

cat > "$tmp/openwrt/include/kernel.mk" <<'EOF'
VERSION:=$(subst -rc,_rc,$(LINUX_VERSION))$(if $(PKG_VERSION),.$(PKG_VERSION))-r$(if $(PKG_RELEASE),$(PKG_RELEASE),$(LINUX_RELEASE))
EOF

bash "$PROJECT_DIR/scripts/patch-apk-kernel-version.sh" "$tmp/openwrt" >/dev/null
grep -q '$(findstring -rc,$(LINUX_VERSION))' "$tmp/openwrt/include/kernel.mk" \
  || { echo "未写入 -rc 兼容改写"; exit 1; }

# 幂等：再跑一次不应叠加
before="$(wc -l < "$tmp/openwrt/include/kernel.mk")"
bash "$PROJECT_DIR/scripts/patch-apk-kernel-version.sh" "$tmp/openwrt" >/dev/null
after="$(wc -l < "$tmp/openwrt/include/kernel.mk")"
[ "$before" = "$after" ] || { echo "脚本非幂等"; exit 1; }

# 用 make 展开真实变量值；-rc 必须得到 apk 合法版本号，正式版保持原样
if command -v make >/dev/null 2>&1; then
  cat > "$tmp/Makefile" <<'EOF'
include openwrt/include/kernel.mk
show:
	@echo $(VERSION)
EOF

  rc_version="$(make -s -C "$tmp" show LINUX_VERSION=7.4-rc5 PKG_VERSION=1.0 PKG_RELEASE=5)"
  [ "$rc_version" = "7.4_rc5_p1_p0-r5" ] \
    || { echo "-rc 版本号展开错误: $rc_version"; exit 1; }

  rc_multi="$(make -s -C "$tmp" show LINUX_VERSION=7.4-rc6 PKG_VERSION=2.3.4 PKG_RELEASE=5)"
  [ "$rc_multi" = "7.4_rc6_p2_p3_p4-r5" ] \
    || { echo "-rc 多段版本号展开错误: $rc_multi"; exit 1; }

  rc_no_pkgver="$(make -s -C "$tmp" show LINUX_VERSION=7.4-rc6 PKG_RELEASE=5)"
  [ "$rc_no_pkgver" = "7.4_rc6-r5" ] \
    || { echo "-rc 无 PKG_VERSION 展开错误: $rc_no_pkgver"; exit 1; }

  rc_bad_pkgver="$(make -s -C "$tmp" show LINUX_VERSION=7.4-rc6 PKG_VERSION=1.0-beta PKG_RELEASE=5)"
  [ "$rc_bad_pkgver" = "7.4_rc6-r5" ] \
    || { echo "-rc 非数字 PKG_VERSION 应丢弃: $rc_bad_pkgver"; exit 1; }

  stable_version="$(make -s -C "$tmp" show LINUX_VERSION=7.3.8 PKG_VERSION=1.0 PKG_RELEASE=5)"
  [ "$stable_version" = "7.3.8.1.0-r5" ] \
    || { echo "正式版版本号被意外改写: $stable_version"; exit 1; }
else
  # 本机没有 make（例如 Windows Git Bash）时退化为字符串断言
  grep -Fq '_p$(subst .,_p,$(PKG_VERSION))),.$(PKG_VERSION)' "$tmp/openwrt/include/kernel.mk" \
    || { echo "-rc 分支的改写表达式缺失"; exit 1; }
  echo "注意：本机无 make，跳过展开验证（CI 上会真实展开）"
fi

# 严格模式：格式不符时失败
mkdir -p "$tmp/bad/include"
echo 'VERSION:=something-else' > "$tmp/bad/include/kernel.mk"
if APK_VERSION_STRICT=1 bash "$PROJECT_DIR/scripts/patch-apk-kernel-version.sh" "$tmp/bad" >/dev/null 2>&1; then
  echo "严格模式未在格式不匹配时失败"; exit 1
fi

echo "OK: apk 版本号改写自检通过（-rc 与正式版均验证）"

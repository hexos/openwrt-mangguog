#!/usr/bin/env bash

# 让 mainline -rc 内核生成的 kmod 版本号满足 apk 的版本语法。
#
# OpenWrt include/kernel.mk 里 kmod 包版本是：
#   VERSION:=$(subst -rc,_rc,$(LINUX_VERSION))$(if $(PKG_VERSION),.$(PKG_VERSION))-r$(...)
# 对 7.4-rc5 + PKG_VERSION=1.0 会变成 7.4_rc5.1.0-r5。apk 不允许 suffix
# (_rc5) 之后再用 '.' 接数字，打包阶段会报：
#   ERROR: info field 'version' has invalid value: package version is invalid
#
# 本脚本在内核版本锁定后、编译之前把 -rc 场景的分隔符改成 '_'：
#   7.4_rc5.1.0-r5  ->  7.4_rc5_1_0-r5
# 非 -rc 版本保持上游写法不变。脚本幂等，可重复执行。
#
# 用法: scripts/patch-apk-kernel-version.sh <openwrt-dir>
#   APK_VERSION_STRICT=1 时，若上游格式变化导致无法识别则失败关闭。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"

OPENWRT_DIR="${1:-${OPENWRT_DIR:-}}"
[ -n "$OPENWRT_DIR" ] || die "用法: $0 <openwrt-dir>"
need_dir "$OPENWRT_DIR"

KERNEL_MK="$OPENWRT_DIR/include/kernel.mk"
[ -f "$KERNEL_MK" ] || die "找不到 $KERNEL_MK，无法修正 apk 版本号"

python3 - "$KERNEL_MK" "${APK_VERSION_STRICT:-0}" <<'PY'
import sys
from pathlib import Path

mk = Path(sys.argv[1])
strict = sys.argv[2] == "1"
text = mk.read_text(encoding="utf-8")

old = ("VERSION:=$(subst -rc,_rc,$(LINUX_VERSION))"
       "$(if $(PKG_VERSION),.$(PKG_VERSION))"
       "-r$(if $(PKG_RELEASE),$(PKG_RELEASE),$(LINUX_RELEASE))")
new = ("VERSION:=$(subst -rc,_rc,$(LINUX_VERSION))"
       "$(if $(PKG_VERSION),$(if $(findstring -rc,$(LINUX_VERSION)),"
       "_$(subst .,_,$(PKG_VERSION)),.$(PKG_VERSION)))"
       "-r$(if $(PKG_RELEASE),$(PKG_RELEASE),$(LINUX_RELEASE))")

if new in text:
    print("apk kernel version: 已应用过 -rc 兼容改写，跳过")
elif old in text:
    mk.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")
    print("apk kernel version: 已把 -rc kmod 版本号改写为 apk 合法格式")
else:
    message = ("apk kernel version: include/kernel.mk 的 VERSION 行格式与预期不符，"
               "请检查上游是否改动 include/kernel.mk")
    if strict:
        raise SystemExit(message)
    print("WARNING: " + message + "；保持上游原样（正式版内核不受影响）")
PY

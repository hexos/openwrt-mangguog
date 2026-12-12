#!/usr/bin/env bash
# 从 87-7.3 移植的温度显示 / 风扇控制中心自检（适配 M28C / RK3528）。
# 不依赖 OpenWrt 源码。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LP="$PROJECT_DIR/local-packages"
PKGS="$PROJECT_DIR/profiles/m28c/packages.txt"

# ---- fancontrol 守护进程包 ----
fc="$LP/fancontrol"
[ -f "$fc/Makefile" ] || { echo "缺少 fancontrol/Makefile"; exit 1; }
[ -f "$fc/files/fancontrol" ] || { echo "缺少 fancontrol 二进制"; exit 1; }
[ -f "$fc/files/fancontrol.init" ] || { echo "缺少 init 脚本"; exit 1; }
[ -f "$fc/files/fancontrol.config" ] || { echo "缺少默认配置"; exit 1; }
[ -x "$fc/files/99-fancontrol-paths" ] || { echo "缺少路径自适应脚本或不可执行"; exit 1; }

# 二进制必须是 aarch64（M28C 为 armv8）
head -c 20 "$fc/files/fancontrol" | grep -q $'\x7fELF' || { echo "fancontrol 不是 ELF"; exit 1; }
if command -v file >/dev/null 2>&1; then
  file "$fc/files/fancontrol" | grep -qi 'aarch64' || { echo "fancontrol 不是 aarch64"; exit 1; }
else
  # 无 file 命令时直接读 ELF e_machine（183 = AArch64）
  python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(20); assert d[:4]==b"\x7fELF" and struct.unpack("<H",d[18:20])[0]==183' \
    "$fc/files/fancontrol" || { echo "fancontrol 不是 aarch64"; exit 1; }
fi

grep -q 'DEPENDS:=+kmod-hwmon-pwmfan' "$fc/Makefile" || { echo "fancontrol 缺少 pwmfan 依赖"; exit 1; }
grep -q 'INSTALL_BIN) $(PKG_BUILD_DIR)/fancontrol' "$fc/Makefile" || { echo "fancontrol 未安装二进制"; exit 1; }
grep -q 'thermal_zone0/temp' "$fc/files/fancontrol.config" || { echo "默认配置缺少热区路径"; exit 1; }
grep -q "fan_rpm_file ''" "$fc/files/fancontrol.config" || { echo "默认配置应留空转速反馈"; exit 1; }

# ---- LuCI 风扇界面 ----
ui="$LP/luci-app-fancontrol"
[ -f "$ui/files/fancontrol.lua" ] || { echo "缺少 Lua 控制器"; exit 1; }
[ -f "$ui/files/view/main.htm" ] || { echo "缺少 main.htm"; exit 1; }
grep -q '+luci-lua-runtime' "$ui/Makefile" || { echo "界面包缺少 luci-lua-runtime 依赖"; exit 1; }

# ---- 温度包（已改名适配 M28C）----
tp="$LP/luci-app-m28c-temp"
[ -x "$tp/files/tempinfo" ] || { echo "缺少 tempinfo 或不可执行"; exit 1; }
sh -n "$tp/files/tempinfo" || { echo "tempinfo 语法错误"; exit 1; }
# 用 rpcd shell 插件，不能用 ucode 插件：ucode 插件依赖 rpcd-mod-ucode / ucode-mod-fs，
# 这两个包在部分 feed 组合里缺失会让整个包被 Kconfig 丢弃。
[ -x "$tp/files/rpcd-m28c" ] || { echo "缺少 rpcd shell 插件或不可执行"; exit 1; }
sh -n "$tp/files/rpcd-m28c" || { echo "rpcd shell 插件语法错误"; exit 1; }
[ ! -e "$tp/files/m28c.uc" ] || { echo "不应再有 ucode 对象（已改用 shell 插件）"; exit 1; }
grep -q 'usr/libexec/rpcd/m28c' "$tp/Makefile" || { echo "Makefile 未安装 rpcd shell 插件"; exit 1; }
if grep -E '^[[:space:]]*DEPENDS:=' "$tp/Makefile" | grep -q 'rpcd-mod-ucode\|ucode-mod-fs'; then
  echo "Makefile 仍依赖 ucode 相关包，会导致包被 Kconfig 丢弃"; exit 1
fi
[ -f "$tp/files/acl.json" ] || { echo "缺少 ACL"; exit 1; }
[ -f "$tp/files/11_temperature.js" ] || { echo "缺少状态页 include"; exit 1; }
grep -q "object: 'm28c'" "$tp/files/11_temperature.js" || { echo "状态页未使用 m28c 对象"; exit 1; }
grep -q '"m28c": \[ "tempinfo" \]' "$tp/files/acl.json" || { echo "ACL 未适配 m28c 对象"; exit 1; }
python3 -c 'import json,sys;json.load(open(sys.argv[1]))' "$tp/files/acl.json" || { echo "ACL JSON 非法"; exit 1; }

# ---- 板级 DTS：风扇 cooling-map 已移除，pwm1 归用户态独占 ----
dts="$PROJECT_DIR/board/m28c/kernel/base/dts/rk3528-mangopi-m28c.dts"
grep -q 'fan: pwm-fan {' "$dts" || { echo "DTS 缺少 fan 节点"; exit 1; }
if awk '/cooling-maps \{/,/^\t\};/' "$dts" | grep -q 'cooling-device = <&fan'; then
  echo "DTS 仍保留内核 thermal 的 fan cooling-map，会与 fancontrol 冲突"; exit 1
fi

# ---- 包清单 ----
for p in fancontrol luci-app-fancontrol luci-app-m28c-temp kmod-hwmon-pwmfan \
         luci-lua-runtime; do
  grep -qx "$p" "$PKGS" || { echo "packages.txt 缺少 $p"; exit 1; }
done

# ---- 功能测试：模拟 sysfs 验证 tempinfo 探测与数值校验 ----
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
TI="$tp/files/tempinfo"

# 场景1：RK 常见 cpu-thermal，45230 毫度 → 45.2°C
mkdir -p "$tmp/t1/thermal/thermal_zone0" "$tmp/t1/hwmon/empty"
echo "cpu-thermal" > "$tmp/t1/thermal/thermal_zone0/type"
echo "45230" > "$tmp/t1/thermal/thermal_zone0/temp"
out="$(TEMPINFO_THERMAL_PATH="$tmp/t1/thermal" TEMPINFO_HWMON_PATH="$tmp/t1/hwmon" sh "$TI")"
[ "$out" = "CPU: 45.2°C" ] || { echo "场景1失败: $out"; exit 1; }

# 场景2：zone0 读数无效，zone1 的 soc-thermal 有效
mkdir -p "$tmp/t2/thermal/thermal_zone0" "$tmp/t2/thermal/thermal_zone1" "$tmp/t2/hwmon/empty"
echo "soc_thermal" > "$tmp/t2/thermal/thermal_zone0/type"
echo "0" > "$tmp/t2/thermal/thermal_zone0/temp"
echo "cpu-thermal" > "$tmp/t2/thermal/thermal_zone1/type"
echo "51200" > "$tmp/t2/thermal/thermal_zone1/temp"
out="$(TEMPINFO_THERMAL_PATH="$tmp/t2/thermal" TEMPINFO_HWMON_PATH="$tmp/t2/hwmon" sh "$TI")"
[ "$out" = "CPU: 51.2°C" ] || { echo "场景2失败: $out"; exit 1; }

# 场景3：无 thermal_zone，回退 hwmon temp1_input（排除无线芯片）
mkdir -p "$tmp/t3/thermal" "$tmp/t3/hwmon/hwmon0" "$tmp/t3/hwmon/hwmon1"
echo "rk3528-thermal" > "$tmp/t3/hwmon/hwmon0/name"
echo "38700" > "$tmp/t3/hwmon/hwmon0/temp1_input"
echo "mt76" > "$tmp/t3/hwmon/hwmon1/name"
echo "60000" > "$tmp/t3/hwmon/hwmon1/temp1_input"
out="$(TEMPINFO_THERMAL_PATH="$tmp/t3/thermal" TEMPINFO_HWMON_PATH="$tmp/t3/hwmon" sh "$TI")"
[ "$out" = "CPU: 38.7°C, WiFi: 60.0°C" ] || { echo "场景3失败: $out"; exit 1; }

# ---- rpcd shell 插件协议：list 出方法表，call 返回合法 JSON ----
RPCD_PLUGIN="$tp/files/rpcd-m28c"
list_out="$(sh "$RPCD_PLUGIN" list)"
[ "$list_out" = '{ "tempinfo": {} }' ] || { echo "rpcd list 输出异常: $list_out"; exit 1; }
printf '%s' "$list_out" | python3 -c 'import json,sys; json.load(sys.stdin)' \
  || { echo "rpcd list 输出不是合法 JSON"; exit 1; }

# 用假的 tempinfo 避免依赖 /sbin
# 注意：不能用 printf 的 \xHH 转义 —— CI 的 /bin/sh 是 dash，POSIX printf
# 只认八进制 \ooo，\x 会被原样输出。这里直接写 UTF-8 的 ° 字节。
fake_ti="$tmp/fake-tempinfo"
printf '#!/bin/sh\necho "CPU: 45.2°C"\n' > "$fake_ti"
chmod +x "$fake_ti"
# 注意：带参数的 JSON 走 stdin，插件必须读掉它才能正常返回
call_out="$(printf '{}' | TEMPINFO_BIN="$fake_ti" sh "$RPCD_PLUGIN" call tempinfo)"
expect_out='{ "tempinfo": "CPU: 45.2°C" }'
[ "$call_out" = "$expect_out" ] || { echo "rpcd call 输出异常: $call_out"; exit 1; }
printf '%s' "$call_out" | python3 -c 'import json,sys; json.load(sys.stdin)' \
  || { echo "rpcd call 输出不是合法 JSON"; exit 1; }

# 空 stdin 也不能卡住（rpcd 在无参数时可能不写内容就关闭管道）
call_out2="$(printf '' | TEMPINFO_BIN="$fake_ti" sh "$RPCD_PLUGIN" call tempinfo)" \
  || { echo "rpcd call 在空 stdin 下失败"; exit 1; }
[ "$call_out2" = "$expect_out" ] || { echo "空 stdin 输出异常: $call_out2"; exit 1; }

# tempinfo 读不到数据时应回退 '?'，而不是输出空串
printf '#!/bin/sh\nexit 0\n' > "$fake_ti"
call_out3="$(printf '{}' | TEMPINFO_BIN="$fake_ti" sh "$RPCD_PLUGIN" call tempinfo)"
[ "$call_out3" = '{ "tempinfo": "?" }' ] || { echo "空温度回退异常: $call_out3"; exit 1; }

echo "OK: M28C 温度显示 / 风扇控制移植自检通过"

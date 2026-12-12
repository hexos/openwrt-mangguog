#!/usr/bin/env bash
# 校验 local-packages/ 下各 Makefile 的包定义名自洽。
#
# 背景：luci-app-m28c-temp 由 luci-app-m87x-temp 改名时，PKG_NAME 改成了 m28c-temp，
# 但 define Package/luci-app-m87x-temp 与 BuildPackage 调用仍保留旧名。OpenWrt 的
# Kconfig 因此拿不到 PACKAGE_luci-app-m28c-temp 符号，包被静默丢弃，构建直到
# 「生成 .config 配置」步骤才报「必需软件包未出现在 .config 中」，白跑一次 CI。
# 本脚本在本地就能拦下这类改名漏改。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LP="$PROJECT_DIR/local-packages"

fail=0
checked=0
skipped=0

report() {
  echo "错误: $1" >&2
  fail=1
}

while IFS= read -r mk; do
  rel="${mk#"$PROJECT_DIR"/}"

  pkg_name="$(sed -n 's/^PKG_NAME[[:space:]]*:=[[:space:]]*\(.*\)$/\1/p' "$mk" | head -1 | tr -d '\r' | xargs || true)"
  [ -n "$pkg_name" ] || continue

  # 内核模块包（KernelPackage）走另一套规则，跳过
  if grep -q 'KernelPackage/' "$mk"; then
    skipped=$((skipped + 1))
    continue
  fi

  # BuildPackage 引用（luci.mk 风格没有显式调用，由 luci.mk 内部完成）
  build_names="$(sed -n 's/.*BuildPackage[[:space:]]*,[[:space:]]*\([A-Za-z0-9._+-]*\).*/\1/p' "$mk" | sort -u)"
  # define Package/<name>，排除 /install、/description 等子定义与 /Default 模板
  define_names="$(sed -n 's/^[[:space:]]*define[[:space:]]\+Package\/\([A-Za-z0-9._+-]*\)[[:space:]]*$/\1/p' "$mk" | sort -u)"

  if [ -z "$build_names" ]; then
    # luci.mk 风格：包名由 PKG_NAME 决定，无需进一步校验
    skipped=$((skipped + 1))
    continue
  fi

  checked=$((checked + 1))

  # 1) PKG_NAME 必须被 BuildPackage 注册，否则 Kconfig 里没有这个包
  if ! printf '%s\n' "$build_names" | grep -qx "$pkg_name"; then
    report "$rel: PKG_NAME=$pkg_name 但 BuildPackage 注册的是 [$(echo "$build_names" | tr '\n' ' ')]"
  fi

  # 2) 每个 BuildPackage 名都要有 Package/<name> 定义与 install 段
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    grep -q "^[[:space:]]*define[[:space:]]\+Package/${name}[[:space:]]*$" "$mk" \
      || report "$rel: BuildPackage,$name 缺少 define Package/$name"
    grep -q "^[[:space:]]*define[[:space:]]\+Package/${name}/install" "$mk" \
      || report "$rel: BuildPackage,$name 缺少 define Package/$name/install"
  done <<<"$build_names"

  # 3) 不允许有没人构建的孤儿定义（改名漏改的典型症状）
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    printf '%s\n' "$build_names" | grep -qx "$name" \
      || report "$rel: 存在 define Package/$name 但未在 BuildPackage 中注册（疑似改名漏改）"
  done <<<"$define_names"
done < <(find "$LP" -name Makefile -not -path '*/.git/*' | sort)

echo "已校验单包 Makefile $checked 个，跳过 $skipped 个（内核模块 / luci.mk 风格）"

if [ "$fail" -ne 0 ]; then
  echo "FAIL: local-packages 包定义名不一致" >&2
  exit 1
fi

echo "OK: local-packages 包定义名自洽"

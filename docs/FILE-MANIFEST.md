# 文件清单

本仓库是 `ImmortalWRT-M28C-Actions-TESTING-YAOF` 的 OpenWrt 上游适配版。
完整的适配原理见 [`OPENWRT-PORTING.md`](OPENWRT-PORTING.md)。

---

## 工作流

| 文件 | 作用 |
| --- | --- |
| `.github/workflows/build-openwrt.yml` | 主构建流程（`workflow_dispatch` + `workflow_call`），从 `openwrt/openwrt` 拉源码 |
| `.github/workflows/build-openwrt-with-private-config.yml` | 私人配置仓库入口，仅转发参数到主流程 |
| `.github/workflows/validate.yml` | `bash -n`、`shellcheck -x`、板级支持 / overlay / QModem / SmartDNS 回归测试 |
| `.github/workflows/track-main.yml` | **新增**：每周跟踪 openwrt main 内核/板级漂移（最小配置 prepare 内核 + DTS 标签预检 + U-Boot 编译） |

## 板级支持（新增）

| 文件 | 说明 |
| --- | --- |
| `board/m28c/kernel/base/dts/rk3528-mangopi-m28.dtsi` | M28C 内核 DTS 头（移植自 ImmortalWrt） |
| `board/m28c/kernel/base/dts/rk3528-mangopi-m28c.dts` | M28C 内核 DTS（已含项目自有风扇曲线，不再依赖补丁） |
| `board/m28c/kernel/<KERNEL_PATCHVER>/dts/` | 可选：按内核版本的 DTS 覆盖副本，优先于 `kernel/base` |
| `board/m28c/uboot/arch/arm/dts/rk3528-mangopi-m28.dtsi` | U-Boot 用板级 DTS 头 |
| `board/m28c/uboot/arch/arm/dts/rk3528-mangopi-m28c.dts` | U-Boot 用板级 DTS |
| `board/m28c/uboot/arch/arm/dts/rk3528-mangopi-m28c-u-boot.dtsi` | U-Boot 板级 dtsi（引用 m28k 的电源初始化） |
| `board/m28c/uboot/arch/arm/dts/rk3528-mangopi-m28k-u-boot.dtsi` | M28K 电源初始化片段（被 m28c 的 dtsi 引用） |
| `board/m28c/uboot/configs/mangopi-m28c-rk3528_defconfig` | U-Boot 板级 defconfig |
| `board/m28c/rockchip-armv8-device.mk` | 追加到 `target/linux/rockchip/image/armv8.mk` 的 `Device/widora_mangopi-m28c` |
| `board/m28c/uboot-rockchip-device.mk` | 插入 `uboot-rockchip/Makefile` 的 U-Boot 变体 + `Build/Prepare` 钩子 |

## 脚本

| 文件 | 作用 |
| --- | --- |
| `scripts/apply-board-support.sh` | **新增**：按 `KERNEL_PATCHVER` 选择 DTS 集（专用副本优先，否则 `kernel/base`），注入内核 DTS、设备定义、U-Boot 变体，并做幂等与位置自检 |
| `scripts/check-dts-labels.sh` | **新增**：`make target/linux/prepare` 之后校验 DTS 引用的 `&label` 是否都在当前内核树中（解析 include 闭包），缺失即失败并给出清单 |
| `scripts/add-feeds.sh` | 合并 `feeds/*.feeds` 到 `feeds.conf.default`（按名称/URL 去重） |
| `scripts/prepare-packages.sh` | 删除冲突官方包、克隆 `package-sources.conf` 源码、更新 smartdns-prebuilt、复制 `local-packages/` |
| `scripts/apply-compile-optimizations.sh` | `-Os`→`-O2`、`-mcpu=generic`→`-march=armv8-a` |
| `scripts/stage-bbrv3-patches.sh` | 按 `KERNEL_PATCHVER` 把 BBRv3 补丁放进 generic backport 目录；缺对应版本时告警回退 BBR v1（`BBRV3_STRICT=1` 强制失败） |
| `scripts/stage-kernel-patches.sh` | generic hack 补丁入树、rockchip 目标补丁 `patch -p1`；缺对应内核版本的目录时告警跳过 |
| `scripts/show-bbr-version.sh` | 从补丁/内核源码读取 `BBR_VERSION`，支持编译前后对比 |
| `scripts/prepare-overlay.sh` | overlay 入口：本地 `files/` 优先，再合并私人仓库 |
| `scripts/stage-overlay.sh` | 落地 `files/` 与 `/usr/bin` 二进制/压缩包 |
| `scripts/overlay-bin-common.sh` | 二进制识别、评分、解压的公共实现 |
| `scripts/fetch-custom-config.sh` | 拉取私人配置仓库并补充缺失文件 |
| `scripts/update-smartdns-prebuilt.sh` | 跟随 PikuZheng/smartdns release 更新预编译包 |
| `scripts/generate-config.sh` | 由 `target.config` + `packages.txt` + extras 生成 `.config` |
| `scripts/common.sh` | 通用日志与断言 |
| `scripts/kernel-release.py` | 解析 kernel.org `mainline`（含 -rc）并生成/校验 `kernel-mainline.json`；`apply` 把版本与源码 SHA256 写入 OpenWrt 内核树 |
| `scripts/prepare-kernel-port.py` | 门禁校验后把 `kernel-ports/<series>` 的 config/补丁/manifest 装进 OpenWrt 源码树；未验证或 `unresolved` 非空即失败关闭 |
| `scripts/sync-kernel-lock.sh` | `kernel-release.py apply` 的兼容入口，默认读 `kernel-mainline.json` |
| `scripts/patch-apk-kernel-version.sh` | 把 `-rc` 内核生成的 kmod 版本号改写为 apk 合法格式，幂等 |

## 配置

| 文件 | 作用 |
| --- | --- |
| `profiles/m28c/target.config` | 目标平台（rockchip/armv8 + M28C）、镜像格式、ccache、BTF/eBPF |
| `profiles/m28c/packages.txt` | 软件包清单（含 `-包名` 禁用项） |
| `configs/custom.config` | 原始 Kconfig 覆盖区 |
| `feeds/third-party.feeds` | 项目默认追加的 feeds |
| `feeds/custom.feeds` | 个人追加的 feeds |
| `feeds/package-sources.conf` | 直接克隆的第三方单包源码（mosdns、v2ray-geodata、momo、argon/aurora/material3） |
| `feeds/packages-to-remove.conf` | 需要从官方 feeds 删除的包（与第三方冲突） |
| `kernel-mainline.json` | 当前 mainline 锁：版本、系列、官方 tarball、SHA256 及其来源 |
| `kernel-ports/<series>/` | 每个内核系列的 OpenWrt 移植集（config、pending/hack/rockchip 补丁、`port.json`、三份 manifest） |

## 本地软件包

| 目录 | 说明 |
| --- | --- |
| `local-packages/aic8800/` | **新增**：AIC8800 SDIO Wi-Fi 驱动（上游没有），含 9 个补丁（第 9 个用于放宽 -Werror） |
| `local-packages/fancontrol/` | 从 87-7.3 移植：aarch64 预编译 PWM 风扇守护进程 + 路径自适应 |
| `local-packages/luci-app-fancontrol/` | 从 87-7.3 移植：LuCI 风扇控制中心（Lua） |
| `local-packages/luci-app-m28c-temp/` | 从 87-7.3 的 `luci-app-m87x-temp` 改名适配：状态页温度显示（rpcd ucode 对象 `m28c`） |
| `local-packages/smartdns-prebuilt/` | SmartDNS 预编译包 Makefile |
| `local-packages/mt5700webui-openwrt-server-main/` | 旧 AT WebUI，带 `.disabled`，默认不编译 |

## 补丁

| 目录 | 说明 |
| --- | --- |
| `patches/kernel/generic/` | generic hack 补丁（MT5700 USB serial ID `3466:3301`） |
| `patches/kernel/rockchip/` | 目标树补丁（可选，当前为空；风扇曲线已并入板级 DTS） |
| `patches/kernel/bbrv3/kernel-6.12/`、`kernel-6.18/`、`kernel-7.4/` | BBRv3 补丁集，按内核版本自动选；7.4 版从 87-7.3 的 7.3 补丁重基线 |

## 测试

| 文件 | 说明 |
| --- | --- |
| `tests/test-board-support.sh` | **新增**：在假 OpenWrt 树上验证板级注入、插入位置、幂等、版本回退 / 版本专用覆盖、DTS 标签预检 |
| `tests/test-usr-bin.sh` | `/usr/bin` overlay 行为 |
| `tests/test-temp-fan.sh` | 从 87-7.3 移植的温度/风扇插件自检（含 tempinfo 模拟 sysfs 测试） |
| `tests/test-apk-version.sh` | apk 版本号改写自检（make 展开验证 -rc 与正式版） |
| `tests/test-bbrv3.sh` | 7.4 BBRv3 补丁存在性与自动选中校验 |
| `tests/test-qmodem-selection.sh` | QModem 选型、旧版 QModem 界面禁用、依赖不误伤 |
| `tests/test-smartdns-prebuilt-update.sh` | smartdns-prebuilt 更新逻辑 |

## 文档

| 文件 | 说明 |
| --- | --- |
| `README.md` | 项目总览、输入参数、差异表、限制 |
| `docs/OPENWRT-PORTING.md` | **新增**：上游适配原理、注入机制、版本限制、维护清单、来源对照 |
| `docs/QUICK-START.md` | 快速开始、私有仓库、常见失败 |
| `docs/PRIVATE-REPO-INTEGRATION.md` | 私人配置仓库完整指南 |
| `docs/BBRV3.md` | BBRv3 补丁集说明 |
| `docs/MAINTENANCE.md` | 维护说明 |
| `docs/IMPROVEMENTS-OVERVIEW.md`、`docs/RELEASE-NOTES-v1.1.0.md`、`docs/USR-BIN-*.md` | 迁移前的历史改进文档（内容已按键名替换，逻辑未变） |
| `docs/FILE-MANIFEST.md` | 本文件 |

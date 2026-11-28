# OpenWrt 上游适配说明（M28C）

这份文档解释本仓库相对原 `ImmortalWRT-M28C-Actions-TESTING-YAOF` 到底改了什么、为什么这么改，以及上游变动后要检查哪些地方。

---

## 1. 背景：上游 OpenWrt 没有 M28C

编译目标是 **Widora / MangoPi M28C**，SoC 为 **Rockchip RK3528**。

上游 `openwrt/openwrt` 的 `target/linux/rockchip/image/armv8.mk` 里，RK3528 相关设备只有：

| 设备 | 说明 |
| --- | --- |
| `hinlink_h28k` | HINLINK H28K |
| `radxa_e20c` | Radxa E20C |
| `radxa_rock-2a` / `radxa_rock-2f` | Radxa ROCK 2A / 2F |

`Device/rk3528` 只是一个 SoC 模板（设置 `SOC` 与 `KERNEL_LOADADDR`），**没有 `widora_mangopi-m28c`**，内核 DTS 里也没有 `rk3528-mangopi-m28c.dts`（主线内核只有 `rk3528-mangopi-m28k.dts`，M28K 与 M28C 不是同一块板）。

因此"把 URL 换成 openwrt"不足以构建出 M28C 固件，必须自带板级支持。原 ImmortalWrt 仓库能直接选 `CONFIG_TARGET_rockchip_armv8_DEVICE_widora_mangopi-m28c`，是因为 ImmortalWrt 自己加了设备定义、DTS 和 U-Boot 变体。

---

## 2. 三个注入点

板级支持放在 `board/m28c/`，由 `scripts/apply-board-support.sh` 在 feeds 准备完之后、内核补丁之前注入。全部操作都是**复制 / 追加 / 按锚点插入**，不修改已有行的内容。

### 2.1 内核 DTS

```text
board/m28c/kernel/base/dts/rk3528-mangopi-m28.dtsi
board/m28c/kernel/base/dts/rk3528-mangopi-m28c.dts
        ↓ 复制
target/linux/rockchip/files/arch/arm64/boot/dts/rockchip/
```

OpenWrt 的 `include/kernel.mk` 里有：

```make
FILES_DIR ?= $(foreach dir,$(wildcard $(CURDIR)/files $(CURDIR)/files-$(KERNEL_PATCHVER)),"$(dir)")
```

`include/quilt.mk` 的 `Kernel/Patch` 会执行 `$(CP) $(kernel_files) $(LINUX_DIR)/`，也就是把
`target/linux/<target>/files/`（以及 `files-<内核版本>/`）覆盖到内核源码树。所以把 DTS 放进
`target/linux/rockchip/files/arch/arm64/boot/dts/rockchip/` 后，`makemenuconfig`/内核构建就能看到它，
`DEVICE_DTS := rk3528-mangopi-m28c` 才能找到 dtb。

> 也可以用 `files-6.18/` 这种按内核版本分目录的写法；本仓库只有一份 6.18 适配的 DTS，所以用 `files/`。

### 2.2 设备定义

```text
board/m28c/rockchip-armv8-device.mk
        ↓ 追加到文件末尾
target/linux/rockchip/image/armv8.mk
```

追加内容（见源文件）核心是：

```make
define Device/widora_mangopi-m28c
  $(Device/rk3528)
  DEVICE_VENDOR := Widora
  DEVICE_MODEL := MangoPi M28C
  DEVICE_DTS := rk3528-mangopi-m28c
  UBOOT_DEVICE_NAME := mangopi-m28c-rk3528
  DEVICE_PACKAGES := kmod-hwmon-pwmfan
endef
TARGET_DEVICES += widora_mangopi-m28c
```

几点说明：

- `image/Makefile` 的 `Device/Default` 默认推导是
  `DEVICE_DTS = $(SOC)-$(lastword $(subst _, ,$(1)))`、`UBOOT_DEVICE_NAME = $(lastword ...)-$(SOC)`，
  对 `widora_mangopi-m28c` 恰好得到 `rk3528-mangopi-m28c` 和 `mangopi-m28c-rk3528`。
  这里仍然**显式写死**，避免上游修改推导规则后静默错位。
- 追加到 `armv8.mk` 末尾是安全的：`image/Makefile` 先 `include $(SUBTARGET).mk`，再 `$(eval $(call BuildImage))`，
  所以文件尾部追加的设备定义同样会被注册。
- `DEVICE_PACKAGES` 只放板级必需的风扇驱动。Wi-Fi（`kmod-aic8800-sdio`）与 `wpad-openssl` 放在
  `profiles/m28c/packages.txt`，这样临时关掉 AIC8800 不会连带破坏设备定义。

### 2.3 U-Boot 变体与板级文件

```text
board/m28c/uboot/                                 ↓ rsync
                                     package/boot/uboot-rockchip/board-support/
board/m28c/uboot-rockchip-device.mk               ↓ 插入到
                                     package/boot/uboot-rockchip/Makefile
                                     （锚点：$(eval $(call BuildPackage/U-Boot)) 之前）
```

插入内容：

```make
UBOOT_TARGETS += mangopi-m28c-rk3528

define U-Boot/mangopi-m28c-rk3528
  $(U-Boot/rk3528/Default)
  NAME:=MangoPi M28C
  BUILD_DEVICES:= \
    widora_mangopi-m28c
endef

define Build/Prepare
	$(call Build/Prepare/Default)
	$(INSTALL_DIR) $(PKG_BUILD_DIR)/arch/arm/dts
	$(CP) $(CURDIR)/board-support/arch/arm/dts/* $(PKG_BUILD_DIR)/arch/arm/dts/
	$(INSTALL_DIR) $(PKG_BUILD_DIR)/configs
	$(CP) $(CURDIR)/board-support/configs/* $(PKG_BUILD_DIR)/configs/
endef
```

为什么这么写：

- `UBOOT_TARGETS` 是 `uboot-rockchip/Makefile` 里 `:=` 定义的变体列表，`+=` 追加在 `BuildPackage/U-Boot`
  求值之前即可生效；插入位置必须在这一行之前，否则包不会被注册。
- 上游给新板子加 U-Boot 支持的做法是 `patches/107-...-HINLINK-H28K.patch` 这种补丁，往 U-Boot 源码树里
  塞 `arch/arm/dts/*.dtsi` 与 `configs/*_defconfig`。这里改用 `Build/Prepare` 钩子直接复制文件：
  等价效果，但**不受上游改动行号影响**，不会出现 patch fuzz / `Hunk #1 FAILED`。
- `$(U-Boot/rk3528/Default)` 提供 `BUILD_SUBTARGET`、`ATF`、`TPL`（上游硬编码了
  `rk3528_bl31_v1.20.elf` / `rk3528_ddr_1056MHz_v1.11.bin`），所以本变体会自动跟随上游的 ATF/TPL 版本。
- `NAME` / `BUILD_DEVICES` 决定 `u-boot-mangopi-m28c-rk3528` 包在选中 `widora_mangopi-m28c` 设备时默认开启，
  并让 `UBOOT_DEVICE_NAME`（`image/Makefile` 里的 `pine64-img` 步骤）能找到
  `mangopi-m28c-rk3528-u-boot-rockchip.bin`。

---

## 3. 内核版本跟随 main

板级 DTS 引用了这些 RK3528 节点：

- `&gmac1`、`&sdhci`、`&sdmmc`、`&sdio0`、`&uart0`
- `&soc_thermal`（RK3528 TSADC / thermal zone）
- `&pwm3`、`pwm3m0_pins`（风扇 PWM）
- `&combphy`、`&usb_host0_xhci`、`&usb2phy*`（USB 2.0/3.0）
- `&gpio_leds`、`&rgmii_led1/2`、`&pcfg_pull_*`

其中一部分由 mainline 内核自带，一部分由 openwrt 的 rockchip 回移补丁提供
（`073-1` USB 节点、`161-03` TSADC/soc_thermal、`039-3` inno-usb2 PHY）。
`main` 换内核时，这个补丁栈会变，所以仓库**不固定内核版本**，而是：

### 3.1 DTS 选择：专用副本优先，否则回退基线

```
board/m28c/kernel/<KERNEL_PATCHVER>/dts/   # 1) 该内核版本的专用副本（存在时优先）
board/m28c/kernel/base/dts/                # 2) 通用基线（回退）
```

`scripts/apply-board-support.sh` 每次构建从 `target/linux/rockchip/Makefile` 读
`KERNEL_PATCHVER`，选目录、复制 DTS，并在日志/step summary 里写明用的是哪一份。
main 从 6.18 走到 6.19/7.0 时构建照常继续，不需要改脚本。

### 3.2 DTS 标签预检（编译前 30 秒发现问题）

`scripts/check-dts-labels.sh` 在预检阶段运行。预检是**尽力而为**的：先跑
`make target/linux/prepare`，拿到内核树才做标签比对；拿不到时只告警并打印诊断
（实测上游 `target/linux/prepare` 在 CI 环境里会瞬时返回 0、不产出 `build_dir/target-*/linux-*`），
真正的 DTS 验证由编译阶段完成。标签检查逻辑：

1. 从 `build_dir/target-*/linux-*/arch/arm64/boot/dts/rockchip/` 取**已打补丁**的内核 DTS；
2. 以 `rk3528*.dtsi` 为种子，解析 `#include "..."` 的传递闭包
   （这样 `rockchip-pinconf.dtsi` 里的 `pcfg_pull_up` 才不会误报）；
3. 收集我们板级 DTS 里所有 `&label` 引用，与闭包内定义的标签做差集；
4. 缺任何一个就失败，并打印缺失清单 + 处理建议。

只统计 RK3528 闭包而不是整个 `rockchip/` 目录，是为了避免别的 SoC 恰好有同名标签
（例如 `rk3568` 的 `pwm3`）掩盖真实问题。

### 3.3 缺标签时怎么办

假设 main 用上了新内核，预检报 `&usb_host0_xhci` 缺失：

```bash
mkdir -p board/m28c/kernel/<新版本>/dts
cp board/m28c/kernel/base/dts/* board/m28c/kernel/<新版本>/dts/
# 修改 <新版本>/dts 里的节点引用，然后提交
```

下次构建会自动使用该版本专用副本，`kernel/base` 不受影响（仍服务旧内核）。
只有在所有内核版本都适用时才回头合并进 `base`。

### 3.4 其他随版本降级的项

| 项 | 行为 |
| --- | --- |
| BBRv3 补丁 | 该内核版本没有本地补丁集 → 告警 + 回退 BBR v1（写 `.bbrv3-skipped` 标记，工作流据此调整版本比对）；`BBRV3_STRICT=1` 则失败 |
| generic hack 补丁 | `target/linux/generic/hack-<ver>` 不存在 → 告警并跳过 |
| rockchip 目标补丁目录 | 当前为空（风扇曲线已并入 DTS），无补丁时直接跳过 |

### 3.5 每周漂移检测

`.github/workflows/track-main.yml`（每周一 02:00 Asia/Shanghai + 手动触发）会自动：

1. 拉取 `main`（可指定 ref）
2. 注入板级支持
3. 用最小配置（只选目标/设备）`make defconfig`
4. `make target/linux/prepare` + `check-dts-labels.sh`
5. `make tools/install` + `make toolchain/install` + `make target/linux/compile`（真实编译内核 = 最可靠验证）
6. 编译 U-Boot 变体（验证 defconfig/DTS 链；可关）

它失败就说明"main 变了、板级支持需要跟进"，日志里直接给出缺失标签清单。

> 想临时跳过一次标签预检（例如确认是上游临时回归）：`OPENWRT_SKIP_DTS_CHECK=1`。

---

## 4. 软件包层面的适配

| 原配置 | 问题 | 处理 |
| --- | --- | --- |
| `CONFIG_LUCI_LANG_zh_Hans=y` | 上游 luci.mk 里 i18n 包 `HIDDEN:=1` + `DEFAULT:=LUCI_LANG_zh_Hans||(ALL&&m)`，直接选包无效 | **保留**该总开关（首次构建实测：删掉后 `luci-i18n-base-zh-cn` 被 defconfig 丢弃） |
| `luci-app-cpufreq` + `luci-i18n-cpufreq-zh-cn` | 上游没有它依赖的 `cpufreq` 用户态包 | 从 `packages.txt` 移除，需要时自行加 feed |
| `luci-theme-argon` / `luci-app-argon-config` | 上游 luci feed 不带 argon | 在 `feeds/package-sources.conf` 加 `jerrykuku/luci-theme-argon`、`jerrykuku/luci-app-argon-config` |
| `kmod-aic8800-sdio` + 固件 | 上游没有 `package/kernel/aic8800` | 仓库内置 `local-packages/aic8800`（Makefile + 8 个补丁，来源 ImmortalWrt） |
| `smartdns` 预编译 | 上游 `feeds/packages/net/smartdns` 会被替换 | `packages-to-remove.conf` 已按 PKG_NAME 清理，`prepare-packages.sh` 会自动搜索删除 |
| `kmod-nft-tproxy`、`kmod-nft-socket`、`kmod-dummy`、`kmod-inet-diag` 等 | 曾担心是 ImmortalWrt 专有 | 已确认上游 `package/kernel/linux/modules/*.mk` 都有定义，无需改动 |

`prepare-packages.sh` 会把 `local-packages/*` 复制成 `package/local/<name>`，所以 aic8800 不需要额外脚本。

### 配置审计

`make defconfig` 对"Kconfig 里不存在的包"是静默丢弃的，所以工作流在 defconfig 之后做了三组检查：

1. **设备符号**：`CONFIG_TARGET_rockchip_armv8_DEVICE_widora_mangopi-m28c=y` 必须存在，否则说明板级支持没注入成功。
2. **必需包**（缺失即失败）：`luci`、`luci-base`、`luci-i18n-base-zh-cn`、`qmodem`、`qmodem-smsd`、
   `luci-app-qmodem-next`、`kmod-aic8800-sdio`、`kmod-nft-tproxy`、`kmod-tcp-bbr`。
3. **可选包**（仅 warning）：主题、mosdns、v2ray-geodata、ddns-scripts、bpftool 等。
4. **禁用包**（出现即失败）：旧版 `luci-app-qmodem`（与 next 互斥）、`qmodem_monitor`、旧 at-webserver、smartdns、luci-app-ddns、luci-proto-qmi/mbim。
   注意 `ubus-at-daemon`/`tom_modem`/`sms-tool_q`/`modem_scan`/`sms-forwarder-next` 是 QModem 的硬依赖，不能再禁用。

---

## 5. 上游变动后的维护检查清单

| 上游可能变化 | 需要检查的地方 |
| --- | --- |
| `Device/rk3528` 模板改名 / 改语义 | `board/m28c/rockchip-armv8-device.mk` |
| `image/Makefile` 的 `Device/Default` 推导规则 | 同上（我们已显式指定 `DEVICE_DTS` / `UBOOT_DEVICE_NAME`） |
| `uboot-rockchip/Makefile` 结构（`UBOOT_TARGETS`、`BuildPackage/U-Boot` 锚点） | `scripts/apply-board-support.sh` 里的锚点与 `tests/test-board-support.sh` |
| U-Boot 升到新版本、`U-Boot/rk3528/Default` 变化 | 一般无需改；若 ATF/TPL 变量改名，`uboot-rockchip-device.mk` 需跟进 |
| 主线内核补上 `rk3528-mangopi-m28c.dts` | 可删除 `board/m28c/kernel/*/dts/*`，改回上游自带 DTS（注意保留项目风扇曲线） |
| luci feed 加了 `LUCI_LANG` 语言总开关 | 可把 `CONFIG_LUCI_LANG_zh_Hans=y` 加回 `packages.txt` |
| 上游合入 `package/kernel/aic8800` | 删除 `local-packages/aic8800`，改用上游包 |
| rockchip `KERNEL_PATCHVER` 变化 | 无需改代码：自动改用新版内核；若 `check-dts-labels.sh` 报缺失，加 `board/m28c/kernel/<新版本>/dts/` 覆盖副本 |
| `make target/linux/prepare` 行为变化 | `scripts/check-dts-labels.sh`（内核目录探测）与 `track-main.yml` |
| `target/linux/generic/{backport,hack,pending}` 目录改名 | `scripts/stage-bbrv3-patches.sh`、`scripts/stage-kernel-patches.sh`（只在缺目录时告警） |
| generic backport 目录变化 | `scripts/stage-bbrv3-patches.sh`（自动按 `KERNEL_PATCHVER` 找目录） |

每次改动后跑一遍 `validate.yml`（或本地 `bash tests/test-board-support.sh`），它会用一棵"假 OpenWrt 树"
验证注入脚本：DTS 是否落地、设备定义是否追加、U-Boot 变体是否插在 `BuildPackage` 之前、是否幂等、
6.12 树是否被正确拒绝。

---

## 6. 文件来源对照

| 本仓库文件 | 来源 |
| --- | --- |
| `board/m28c/kernel/base/dts/rk3528-mangopi-m28.dtsi`、`rk3528-mangopi-m28c.dts` | ImmortalWrt `target/linux/rockchip/files/arch/arm64/boot/dts/rockchip/`（master 与 `openwrt-25.12` 内容一致）；M28C DTS 已并入项目自有风扇曲线，因此不再有 `901-*` 补丁 |
| `board/m28c/uboot/arch/arm/dts/rk3528-mangopi-m28*.dts(i)` | ImmortalWrt `package/boot/uboot-rockchip/src/arch/arm/dts/` |
| `board/m28c/uboot/configs/mangopi-m28c-rk3528_defconfig` | ImmortalWrt `package/boot/uboot-rockchip/src/configs/` |
| `local-packages/aic8800/` | ImmortalWrt `package/kernel/aic8800/`（含 `patches/`） |
| `patches/kernel/generic/999-usb-serial-option-add-mt5700-3466-3301.patch` | 原仓库自带 |
| `patches/kernel/rockchip/` | 空目录 + README（原 `901-*` 风扇曲线补丁已并入 `board/m28c/kernel/base/dts/`） |
| `patches/kernel/bbrv3/` | 原仓库自带 |

所有移植文件保留原始 SPDX 头（GPL-2.0 / GPL-2.0-or-later OR MIT）。

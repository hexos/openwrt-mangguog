# OpenWrt M28C 自动构建（kernel.org mainline 跟踪版）

用 GitHub Actions 从**上游** [`openwrt/openwrt`](https://github.com/openwrt/openwrt.git) 源码编译 **Widora / MangoPi M28C（RK3528）** 固件。

本项目是从 `ImmortalWRT-M28C-Actions-TESTING-YAOF` 移植过来的：源码仓库由 ImmortalWrt 换成上游 OpenWrt，设备板级支持（内核 DTS、设备定义、U-Boot 变体）改由本仓库自带并注入，其余构建流水线（feeds、第三方包、BBRv3、私人配置、overlay、产物归档）保持原有行为。

本仓库 `openwrt-mangguog` 是 [`hexos/openwrt-mangguo`](https://github.com/hexos/openwrt-mangguo) 的衍生版：流水线、板级支持、feeds、本地包全部沿用，唯一区别是**内核从跟踪 stable 点版本改成跟踪 kernel.org 最新 mainline（含 -rc）**。

> **上游目前没有 M28C 这个设备。** 所以本仓库不是"改个 URL 就能用"的配置仓库，它自带一份 M28C 板级支持层。细节见 [docs/OPENWRT-PORTING.md](docs/OPENWRT-PORTING.md)。

---

## 快速使用

1. Fork / 推送本仓库到你的 GitHub。
2. Actions → **编译 OpenWrt M28C 固件** → Run workflow。
3. 默认使用已审计的 OpenWrt 提交 `ce51f2ff0f34914f9c8d0fee7ef3bf6d2d292d20`；不要改成未审计的滚动 `main`。
4. 编译完成后在 Actions 运行页下载 `openwrt-<run>-m28c-main` 产物，里面的
   `targets/rockchip/armv8/` 下是 `sysupgrade.img.gz` 等固件。

带私人配置仓库的入口是 **编译 OpenWrt M28C 固件（支持私人配置仓库）**，参数完全一致。

### 最近一次成功构建

- 运行记录：[46188048076](https://github.com/hexos/openwrt-mangguog/actions/runs/46188048076)
- 内核：**Linux 7.4-rc4**（kernel.org mainline，含 -rc），包管理器：opkg（`.ipk`）
- 产物工件：`openwrt-4-m28c-ce51f2ff0f34914f9c8d0fee7ef3bf6d2d292d20（53 MB）`
- 固件文件：`openwrt-rockchip-armv8-widora_mangopi-m28c-squashfs-sysupgrade.img.gz`（47.8 MB），SHA256 `4a61e9185bef43879c62987eb3a49d9c413d9f1ef3a1a9c6eafc2f239b282f1c`


### 工作流输入

| 输入 | 默认 | 说明 |
| --- | --- | --- |
| `openwrt_ref` | `ce51f2ff0f34914f9c8d0fee7ef3bf6d2d292d20` | 已审计的 OpenWrt 提交；mainline 内核更新由 `kernel-mainline.json` 和 kernel.org 解析器控制 |
| `profile` | `m28c` | 编译配置方案，对应 `profiles/<profile>/` |
| `custom_config_repo` | 空 | 私人配置仓库 URL；留空只用本地 overlay |
| `custom_config_branch` | `main` | 私人仓库分支 / 标签 |
| `custom_config_required` | `false` | 私人仓库拉取失败是否终止构建 |
| `extra_feeds` | 空 | 追加 feeds，每行一个 `src-git ...` |
| `extra_packages` | 空 | 追加软件包；`-包名` 表示禁用 |
| `extra_config` | 空 | 追加原始 `.config` 行 |
| `upload_packages` | `false` | 是否把 `bin/packages` 一起归档 |
| `verbose_fallback` | `true` | 失败后用 `make -j1 V=s` 重试一次 |
| `enable_bbrv3` | `true` | 注入内置 BBRv3 补丁；关掉就用上游 BBR v1 |

---

## 与 ImmortalWrt 版的核心差异

| 项目 | ImmortalWrt 版 | 本仓库（OpenWrt 上游） |
| --- | --- | --- |
| 源码 | `immortalwrt/immortalwrt` | `openwrt/openwrt` |
| 设备支持 | 上游自带 `widora_mangopi-m28c` | **上游没有**，由 `board/m28c` + `scripts/apply-board-support.sh` 注入 |
| LuCI 中文 | `CONFIG_LUCI_LANG_zh_Hans=y` | 同样保留该总开关（上游也是 HIDDEN 翻译包机制） |
| Wi-Fi 驱动 | 上游 `package/kernel/aic8800` | 仓库内置 `local-packages/aic8800` |
| argon 主题 | ImmortalWrt luci feed 自带 | 用 `jerrykuku` 源码包（`feeds/package-sources.conf`） |
| cpufreq 界面 | ImmortalWrt 的 `luci-app-cpufreq` | 上游无此包，默认不含（可自行加 feed） |
| 配置校验 | 硬校验语言开关 | 硬校验**必需包**是否被 Kconfig 选中，缺失立刻失败 |
| 内核版本 | master=6.18 | **自动跟随 kernel.org mainline（含 -rc）**，板级 DTS 按版本选择 |

### kernel.org mainline 跟踪状态

`.github/workflows/update-kernel-mainline.yml` 每天查询 kernel.org `releases.json` 里 `moniker = mainline` 的条目
（**包含 -rc**，当前锁定 **Linux 7.4-rc4**，2026-11-22 发布），把版本、官方 tarball 地址和真实 SHA256 写进
`kernel-mainline.json`；版本变化时自动提交锁文件，并按移植集门禁决定是否触发构建。

校验值按 kernel.org 实际提供的东西取，绝不编造：

| 目标 | 官方 tarball | SHA256 来源 |
| --- | --- | --- |
| `-rc`（mainline 开发期） | `https://git.kernel.org/torvalds/t/linux-<ver>.tar.gz` | 流式下载官方 tarball 现算（kernel.org 不发布 -rc 校验文件） |
| 正式版 mainline | `https://cdn.kernel.org/pub/linux/kernel/v<X>.x/linux-<ver>.tar.xz` | 官方 PGP 签名的 `sha256sums.asc` |

版本没变时解析器用 `--reuse` 复用锁里已有的 SHA256，不会每天重复拉 250MB。
OpenWrt 上游 `include/kernel.mk` 原生支持 `-rc`：`LINUX_VERSION` 含 `-rc` 时自动改用
`git.kernel.org/torvalds/t` 和 `.tar.gz`，所以移植集里写 `LINUX_VERSION-7.4 = -rc4` 就够了。

**7.4-rc4 已在 OpenWrt 集成环境验证通过。** `kernel-ports/7.4/` 起点是
`kernel-ports/7.3/`（针对 7.3.6 的完整移植集）的机械复制，现已按 7.4-rc4 重做并验证：

- 62/62 个 pending/hack/rockchip 补丁在 vanilla 7.4-rc4 上按序、零 fuzz 应用；
  `100-compiler.h-only-include-asm-rwonce.h` 在 7.4 已失效被移除（`compiler.h` 不再包含 `asm/rwonce.h`），
  166/201/206/721 四个补丁按上游改动重做。
- config 按 7.4-rc4 的 Kconfig 重算（`generic/config-7.4` 9863 行、`armv8/config-7.4` 782 行），
  消除了 `syncconfig` 的 `(NEW)` 符号——第一次 CI 正是死在 `ARCH_GOOGLE (NEW)` 上。
- OpenWrt 集成验证（[run 46152939491](https://github.com/hexos/openwrt-mangguog/actions/runs/46152939491)）：
  `make target/linux/compile` 通过，M28C 的 `dtbs_check` 与移植集三个 binding 的 `dt_binding_check` 通过。
- 本地另有交叉编译复验（x86 主机 + `aarch64-linux-gnu-gcc` 13.3）：`Image`、`modules`、M28C dtb 全部编译通过。

`port.json` 的 `validated` 已置真（`ordered_patch_apply` / `kernel_compile` / `dtbs_check` 全 true，
`ordered_patch_count` 62），`unresolved` 为空，**固件构建闸门已放行**。硬件启动仍未在真机验证
（`hardware_boot: false`）。mainline 大约每周换一次版本，换系列（7.4 → 7.5）时没有 `kernel-ports/<series>` 目录，
解析器直接拒绝，构建立刻失败关闭，不会回退旧系列。

M28C 板级 DTS 仍按以下顺序选取：

1. `board/m28c/kernel/<KERNEL_PATCHVER>/dts/` —— 专用副本
2. `board/m28c/kernel/base/dts/` —— 通用基线

自动 mainline 更新工作流不会向旧源仓库（`openwrt-mangguo`）写入。

---

## 目录结构

```text
.github/workflows/
  build-openwrt.yml                     # 主构建（dispatch + workflow_call）
  build-openwrt-with-private-config.yml # 私人配置入口包装
  update-kernel-mainline.yml            # 每日跟踪 kernel.org mainline（含 -rc）并提交锁
  validate-kernel-7.4.yml               # 只用工具链+内核验证 7.4 移植集（不发布固件）
  track-main.yml                        # 每周检测 openwrt main 与板级支持的漂移
  validate.yml                          # bash -n / shellcheck / 回归测试
kernel-mainline.json                    # 当前锁：mainline 版本 + 官方 tarball + SHA256
kernel-ports/<series>/                  # 每个内核系列的 OpenWrt 移植集（config/补丁/manifest）
board/m28c/                             # M28C 板级支持（从 ImmortalWrt 移植）
  kernel/base/dts/                      # 通用 DTS 基线
    rk3528-mangopi-m28.dtsi             # 内核 DTS 头
    rk3528-mangopi-m28c.dts             # 内核 DTS（含项目自有风扇曲线）
  kernel/<KERNEL_PATCHVER>/dts/         # 可选：按内核版本的 DTS 覆盖副本（优先于 base）
  uboot/arch/arm/dts/                   # U-Boot 板级 DTS
  uboot/configs/mangopi-m28c-rk3528_defconfig
  rockchip-armv8-device.mk              # 追加到 image/armv8.mk 的设备定义
  uboot-rockchip-device.mk              # 插入 uboot-rockchip/Makefile 的变体 + Build/Prepare
configs/custom.config                   # 原始 Kconfig 覆盖区
feeds/
  third-party.feeds / custom.feeds      # 追加 feeds
  package-sources.conf                  # 直接克隆的第三方单包源码
  packages-to-remove.conf               # 与第三方冲突、要删掉的官方包
local-packages/
  aic8800/                              # AIC8800 Wi-Fi 驱动（上游没有）
  smartdns-prebuilt/                    # SmartDNS 预编译包
  mt5700webui-.../                      # 旧 AT WebUI（.disabled，默认不编）
patches/kernel/
  generic/                              # generic hack 补丁（USB serial MT5700）
  rockchip/                             # 目标树补丁（M28C 风扇曲线）
  bbrv3/kernel-6.12, kernel-6.18        # BBRv3 补丁集（按内核版本自动选）
profiles/m28c/
  target.config                         # 目标平台 / 内核 / 镜像选项
  packages.txt                          # 软件包清单
scripts/                                # feeds / 包 / 补丁 / overlay / 板级支持
tests/                                  # 回归测试（CI 与本地都能跑）
docs/                                   # 移植说明、维护、历史改进文档
```

---

## 构建流程（工作流步骤）

1. 拉取本仓库 → 解析 `openwrt_ref` → 释放磁盘 → 装编译依赖
2. `git init` + `git fetch --depth=1` 上游 OpenWrt，检出对应提交
3. 解析 kernel.org 最新 mainline → 装对应 `kernel-ports/<series>` 移植集 → 写入 `LINUX_VERSION` 与源码 SHA256 → 打印内核信息
4. 恢复 `dl/` 与 ccache 缓存
5. `scripts/add-feeds.sh` 合并 feeds → `feeds update/install -a` → `scripts/prepare-packages.sh`（第三方源码、aic8800、smartdns-prebuilt、local-packages）→ 编译优化
6. **`scripts/apply-board-support.sh` 注入 M28C 板级支持**（按内核版本选 DTS）
7. 注入内核补丁（BBRv3 + generic hack + rockchip 目标补丁）→ 计算 BBRv3 实际生效状态
8. 打印/记录 BBR 版本
9. 放置 overlay（本地 `files/` 优先，其次私人配置仓库）
10. 生成 `.config` → `make defconfig` → **配置审计**（设备符号 / 必需包 / 禁用包）
11. **内核预检（尽力而为）：`make target/linux/prepare` + `scripts/check-dts-labels.sh`；拿不到内核树只告警，真正的 DTS 验证在编译阶段**
12. `make download` → `make -j$(nproc)`（失败可 `-j1 V=s` 重试）
13. 对比编译前后 BBR 版本 → 收集产物 → 上传 artifact

第 10 步报"必需软件包未出现"，说明上游 feed 变了或依赖不满足；第 11 步报"缺失 `&label`"，
说明新内核改了 RK3528 的 DTS 布局——两者都会在编译前给出可操作的排查信息。

---

## 本地复现（Linux / WSL / GitHub Codespaces）

```bash
git clone https://github.com/openwrt/openwrt.git workdir/openwrt
cd workdir/openwrt && git checkout main && cd ../..

export OPENWRT_DIR="$PWD/workdir/openwrt"

python3 scripts/kernel-release.py resolve --output kernel-mainline.json --reuse kernel-mainline.json
python3 scripts/prepare-kernel-port.py "$OPENWRT_DIR" --lock kernel-mainline.json   # 需要已验证的移植集
bash scripts/sync-kernel-lock.sh "$OPENWRT_DIR"
scripts/add-feeds.sh "$OPENWRT_DIR"
(cd "$OPENWRT_DIR" && ./scripts/feeds update -a && ./scripts/feeds install -a)
scripts/prepare-packages.sh "$OPENWRT_DIR"
scripts/apply-compile-optimizations.sh "$OPENWRT_DIR"
scripts/apply-board-support.sh "$OPENWRT_DIR"
scripts/stage-bbrv3-patches.sh "$OPENWRT_DIR"
scripts/stage-kernel-patches.sh "$OPENWRT_DIR"
scripts/prepare-overlay.sh "$OPENWRT_DIR"
scripts/generate-config.sh "$OPENWRT_DIR" profiles/m28c
(cd "$OPENWRT_DIR" && make defconfig)
scripts/check-dts-labels.sh "$OPENWRT_DIR"   # 需先 make target/linux/prepare
(cd "$OPENWRT_DIR" && make target/linux/prepare -j8 && make download -j8 && make -j8)
```

注意顺序：`check-dts-labels.sh` 需要内核源码已准备，所以 `make target/linux/prepare`
要在它之前；如果只想做板级自检，直接 `bash tests/test-board-support.sh`（几秒钟，不需要源码）。

回归测试：`bash tests/test-board-support.sh`、`bash tests/test-usr-bin.sh`、`bash tests/test-qmodem-selection.sh`、
`bash tests/test-smartdns-prebuilt-update.sh`，以及内核跟踪相关的 `python3 tests/test-kernel-release.py`、
`python3 tests/test-prepare-kernel-port.py`。

---

## 已知缺口 / 需要你决定的部分

以下项目在上游 OpenWrt 里没有对应包，本仓库的处理方式是"去掉或替换"，不会静默变成半残固件：

- **kernel-ports/7.4 已通过 OpenWrt 集成验证**（内核编译 + dtbs_check），但 `hardware_boot: false`：
  固件能编出来，能否在真机点亮仍需你实机烧写一次。
- `luci-app-cpufreq` / `luci-i18n-cpufreq-zh-cn`：上游缺少它依赖的 `cpufreq` 用户态包，默认移除。需要时自己加 feed 并加回 `packages.txt`。
- `CONFIG_LUCI_LANG_zh_Hans`：上游 luci.mk 也有这个 tristate 总开关；翻译包是 HIDDEN 的，只能靠它启用（直接写 `luci-i18n-*-zh-cn=y` 会被 `make defconfig` 覆盖）。配置里已保留。
- `luci-theme-argon` 系列：改从 `jerrykuku` 上游源码包编译；如果上游改了 `LUCI_BASENAME`，`luci-i18n-argon-config-zh-cn` 可能不存在，此时只是 warning，不影响构建。
- AIC8800 驱动随内核/`mac80211` 演进可能编译失败；临时规避：`extra_packages` 填 `-kmod-aic8800-sdio`。
- BBRv3 补丁按内核版本从 `patches/kernel/bbrv3/kernel-<ver>/` 选取。main 换内核后若本仓库还没补齐对应版本，
  会自动跳过并回退 BBR v1（日志与 step summary 里有 warning），不会让构建失败；要强制校验用 `BBRV3_STRICT=1`。
  当前只有 `kernel-6.12` / `kernel-6.18` 两套，7.4 mainline 会自动回退 v1。

---

## 来源与许可

- 板级 DTS / U-Boot 板级文件 / AIC8800 驱动包来自 [ImmortalWrt](https://github.com/immortalwrt/immortalwrt)（GPL-2.0 / GPL-2.0-or-later OR MIT，文件头 SPDX 已保留）。
- 第三方软件包来自各自上游仓库（见 `feeds/package-sources.conf`）。
- 本项目其余脚本沿用原仓库许可。

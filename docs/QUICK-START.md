# 快速开始

## 最少三步

1. 把本仓库推到自己的 GitHub（或直接 fork）。
2. Actions → **编译 OpenWrt M28C 固件** → Run workflow。
3. 使用已审计的 OpenWrt 提交 `ce51f2ff0f34914f9c8d0fee7ef3bf6d2d292d20` 与 `profile=m28c`；结束后在本次运行的
   Artifacts 里下载对应已审计提交的构建产物。内核跟随 kernel.org mainline（当前 7.4-rc4），
   `kernel-ports/7.4` 还是未验证的机械复制，所以完整固件构建会被有意挡住——先跑
   **验证 Linux 7.4-rc4 M28C 内核移植**，见 [`docs/MAINLINE-TRACKING.md`](MAINLINE-TRACKING.md) 第 5 节。

产物结构：

```text
artifacts/openwrt-main-m28c/
├── config.build                          # 本次实际使用的 .config
├── BUILD-INFO.txt                        # ref / profile / 设备 / 构建时间
└── targets/rockchip/armv8/
    ├── ...sysupgrade.img.gz
    ├── ...factory.img.gz
    ├── ...manifest
    └── sha256sums
```

`rockchip/armv8` 下的 `sysupgrade.img.gz` 用于升级，`factory.img.gz`（如果该目标生成）用于首次写卡。

---

## 带私人配置仓库

适合把 `files/`（`/etc/config/network`、mosdns 配置、`/usr/bin` 里的二进制等）放在私有仓库里。

### 1. 建仓库

```text
your-openwrt-configs/
└── files/
    ├── etc/config/
    └── usr/bin/
```

### 2. 加 Secret

仓库 → Settings → Secrets and variables → Actions → New repository secret：

- 名称：`CUSTOM_CONFIG_TOKEN`
- 值：GitHub PAT（`repo` 权限，私有仓库必填）

### 3. 运行带私人配置的工作流

Actions → **编译 OpenWrt M28C 固件（支持私人配置仓库）**，填写：

| 参数 | 示例 |
| --- | --- |
| `custom_config_repo` | `https://github.com/YOUR/your-openwrt-configs.git` |
| `custom_config_branch` | `main` |
| `custom_config_required` | 缺少配置就不该产出固件时设 `true` |

优先级：**本仓库 `files/` > 私人配置仓库**。同名文件以本地为准，私人仓库只补充本地没有的文件。

---

## 常用自定义

### 加一个软件包

`extra_packages` 填写包名即可，例如：

```text
luci-app-sqm
```

### 删掉某个默认包

包名前加 `-`：

```text
-luci-theme-material3 -kmod-aic8800-sdio
```

> 关掉 `kmod-aic8800-sdio` 会同时失去 Wi-Fi（AIC8800 SDIO）。5G 拨号（QModem）不受影响。

### 追加原始 Kconfig

`extra_config`：

```text
CONFIG_TARGET_ROOTFS_PARTSIZE=2048
CONFIG_KERNEL_DEBUG_INFO_BTF=y
```

### 追加第三方 feed

`extra_feeds`，每行一个：

```text
src-git myfeed https://github.com/example/openwrt-packages.git;main
```

长期使用的 feed 建议写进 `feeds/third-party.feeds`。

### 关掉 BBRv3

`enable_bbrv3=false`，回退到 OpenWrt 默认 BBR v1。

---

## 常见失败与处理

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| "缺失 &label"（DTS 标签预检失败） | main 换了内核，RK3528 节点改名/移除 | 按日志清单在 `board/m28c/kernel/<新内核版本>/dts/` 放修正副本，见 `docs/OPENWRT-PORTING.md` 3.3 |
| "内核没有任何 rk3528*.dtsi" | 上游移除了 RK3528 支持或 DTS 布局变化 | 需要人工介入；先看 `docs/OPENWRT-PORTING.md` 第 3 节 |
| "make defconfig 后未选中 M28C 设备" | 板级注入失败 / 上游改了 `armv8.mk` 结构 | 看日志里 `apply-board-support.sh` 的输出，跑 `tests/test-board-support.sh` |
| "以下必需软件包未出现在 .config 中" | 上游 feed 变动或依赖不满足 | 按日志提示 `cd workdir/openwrt && ./scripts/feeds list -r <包名>` 排查 |
| 编译阶段 `kmod-aic8800-sdio` 报错 | AIC8800 驱动与新内核/mac80211 不兼容 | `extra_packages` 加 `-kmod-aic8800-sdio` 先出固件，再单独修驱动 |
| "BBRv3 未生效" warning | 新内核暂无本地 BBRv3 补丁集 | 无需处理（自动回退 BBR v1）；要恢复就把补丁放进 `patches/kernel/bbrv3/kernel-<版本>/bbr3/` |
| BBRv3 补丁 `Hunk FAILED` | 上游 generic backport 变了 | 关 `enable_bbrv3` 先构建，或重做对应版本目录 |

---

## 本地构建

需要 Linux 环境（WSL2 / Codespaces 均可）：

```bash
git clone https://github.com/openwrt/openwrt.git workdir/openwrt
export OPENWRT_DIR="$PWD/workdir/openwrt"

python3 scripts/kernel-release.py resolve --output kernel-mainline.json --reuse kernel-mainline.json
python3 scripts/prepare-kernel-port.py "$OPENWRT_DIR" --lock kernel-mainline.json
bash scripts/sync-kernel-lock.sh "$OPENWRT_DIR"
scripts/add-feeds.sh "$OPENWRT_DIR"
(cd "$OPENWRT_DIR" && ./scripts/feeds update -a && ./scripts/feeds install -a)
scripts/prepare-packages.sh "$OPENWRT_DIR"
scripts/apply-compile-optimizations.sh "$OPENWRT_DIR"
scripts/apply-board-support.sh "$OPENWRT_DIR"          # 按 KERNEL_PATCHVER 选 DTS
scripts/stage-bbrv3-patches.sh "$OPENWRT_DIR"          # 缺对应内核版本会告警回退
scripts/stage-kernel-patches.sh "$OPENWRT_DIR"
scripts/prepare-overlay.sh "$OPENWRT_DIR"
scripts/generate-config.sh "$OPENWRT_DIR" profiles/m28c
(cd "$OPENWRT_DIR" && make defconfig)

# 内核预检：先建 host 工具 + 准备内核，再校验 DTS 标签
(cd "$OPENWRT_DIR" && make tools/install -j8 && make target/linux/prepare -j8)
scripts/check-dts-labels.sh "$OPENWRT_DIR"

(cd "$OPENWRT_DIR" && make download -j8 && make -j8)
```

只跑板级支持逻辑的自检（不下载源码，几秒钟）：

```bash
bash tests/test-board-support.sh
```

更多细节：[`docs/OPENWRT-PORTING.md`](OPENWRT-PORTING.md)、[`docs/MAINLINE-TRACKING.md`](MAINLINE-TRACKING.md)、[`docs/PRIVATE-REPO-INTEGRATION.md`](PRIVATE-REPO-INTEGRATION.md)、[`docs/BBRV3.md`](BBRV3.md)。

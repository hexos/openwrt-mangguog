# kernel.org mainline 跟踪说明

本仓库与 `hexos/openwrt-mangguo` 的唯一区别是内核版本来源：从 stable 点版本改成 **kernel.org 最新 mainline**。
这份文档说明跟踪口径、校验值从哪来、门禁在哪、以及怎么把一个新系列放行。

## 1. 跟踪口径

- 数据源：<https://www.kernel.org/releases.json>，取 `moniker = "mainline"` 且 `iseol = false` 的条目。
- **包含 -rc**：mainline 在合并窗口内就是 `X.Y-rcN`，本仓库照样跟。当前锁定 **Linux 7.4-rc4**（2026-11-22 发布）。
- 不回退：mainline 换系列（`7.4` → `7.5`）时若 `kernel-ports/7.5/` 不存在，流程直接失败关闭，不会偷偷用回 7.4 或 6.18。
- `series_for("7.4-rc4") == "7.4"`：`KERNEL_PATCHVER` 是系列，`LINUX_VERSION-7.4 = -rc4` 才是后缀。

OpenWrt 上游本来就支持 `-rc`：`include/kernel.mk` 在 `LINUX_VERSION` 含 `-rc` 时自动把源码换成
`https://git.kernel.org/torvalds/t/linux-<ver>.tar.gz`，`include/kernel-version.mk` 用
`LINUX_KERNEL_HASH-<完整版本>` 校验下载。所以移植集只需要两行元数据：

```make
LINUX_VERSION-7.4 = -rc4
LINUX_KERNEL_HASH-7.4-rc4 = 9f13091e6dd2d3576ad86e0c42ffa76b9993805a3f3a00f06981b242ea48aef9
```

## 2. 校验值从哪来

kernel.org 对 mainline 的两种形态提供的东西不一样，脚本按实际情况取，绝不编造哈希：

| 形态 | tarball | SHA256 来源 | 锁里的 `sha256_source` |
| --- | --- | --- | --- |
| `-rc` | `git.kernel.org/torvalds/t/linux-<ver>.tar.gz` | 流式下载官方 tarball 现算（无官方校验文件） | `git.kernel.org-tarball` |
| 正式版 | `cdn.kernel.org/pub/linux/kernel/v<X>.x/linux-<ver>.tar.xz` | PGP 签名的 `sha256sums.asc` | `kernel.org-sha256sums.asc` |

- 下载路径做了主机白名单（`www.kernel.org` / `cdn.kernel.org` / `git.kernel.org`），重定向到别处直接报错。
- 现算哈希是流式的，内存里不留 250MB；上限 2GiB。
- `--reuse kernel-mainline.json`：版本和 tarball 地址都没变时复用旧锁里的哈希，不重复下载。
- 想手工确认某个版本的哈希：`python3 scripts/kernel-release.py resolve --sha256 <64位hex> --no-download`。

## 3. 三道门禁

1. **解析层**：`validate_lock()` 要求 `moniker == "mainline"`、`series` 与版本一致、`source` 必须是官方规范 URL、
   `sha256` 必须是 64 位小写十六进制（`x` / `skip` 之类一律拒绝）。
2. **移植层**：`scripts/prepare-kernel-port.py` 要求 `kernel-ports/<series>/port.json` 的
   `unresolved == []`、`validated.ordered_patch_apply/kernel_compile/dtbs_check` 全为 true、`source_openwrt_commit`
   与检出的 OpenWrt 提交一致、三份 manifest 无未解决补丁。任何一条不满足就失败，不做 fallback。
3. **构建层**：`.github/workflows/update-kernel-mainline.yml` 只在 `port_ready == true` 时才调用
   `build-openwrt.yml`；`build-openwrt.yml` 自己也会重新跑解析与移植，两条路径都会失败关闭。

## 4. 每周会发生什么

mainline 大致每周换一次 `-rcN`：

1. 定时任务解析到新版本 → 下载官方 tarball 算出 SHA256 → 锁文件变化 → 自动提交
   `kernel: track kernel.org mainline <版本>`。
2. 同一系列（还是 `7.4`）时 `kernel-ports/7.4` 仍存在，但 `-rcN` 之间的 rebase 不会自动完成，
   所以 `port_ready` 仍取决于 `port.json` 里记录的真实验证状态。**换 `-rcN` 后应当重跑验证工作流**，
   因为 mainline 每个 RC 都可能改动 DTS 布局和驱动接口。
3. 换系列时 `kernel-ports/<新系列>` 不存在 → 构建跳过并留警告，锁仍然更新，保证“版本跟踪”本身不丢。

## 5. 把一个新系列放行

以 7.4 为例：

1. `kernel-ports/7.4/` 已经存在（7.3 的机械复制），先把补丁按 7.4-rc4 现状 rebase；拒绝的补丁要么重做，
   要么在 manifest 里写明排除理由。
2. 跑 `.github/workflows/validate-kernel-7.4.yml`：只编工具链和内核，再跑 `dtbs_check`。
3. 两个都通过后，改 `kernel-ports/7.4/port.json`：`unresolved` 置 `[]`，
   `validated` 改成 `true`（`ordered_patch_apply`、`ordered_patch_count`、`kernel_compile`、`dtbs_check`），
   `status` 写成可构建状态。
4. 三份 manifest 里的 `status` 从 `unvalidated-copy-for-7.4` 改成真实结论，删掉占位的 `unresolved`。
5. 提交后手动 dispatch 一次 `跟踪 kernel.org 最新 mainline`，确认 `port_ready=true` 并跑通一次完整固件构建。

## 6. 常见失败与处理

| 现象 | 含义 | 处理 |
| --- | --- | --- |
| `No prepared OpenWrt rockchip kernel 7.5 port` | 新系列没有移植集 | 建 `kernel-ports/7.5/`，别改锁绕过去 |
| `Port must explicitly record unresolved: []` | `port.json` 仍是未验证状态 | 按第 5 节放行 |
| `Port lacks successful kernel compile and dtbs_check validation` | 没跑过验证工作流 | 跑 `validate-kernel-7.4.yml` |
| `Refusing same-series kernel downgrade` | 锁比移植集基线旧 | 更新移植集基线，或让锁前移 |
| `checksum mismatch` / `Hash mismatch` | tarball 变了或锁被改错 | 重新 `resolve`（不要手工填哈希） |

## 7. 与 `openwrt-mangguo` 的差异清单

| 项 | openwrt-mangguo | openwrt-mangguog（本仓库） |
| --- | --- | --- |
| 版本来源 | `releases.json` 的 `latest_stable` | `releases.json` 的 `mainline`（含 -rc） |
| 锁文件 | `kernel-stable.json` | `kernel-mainline.json` |
| 校验值 | 只认 `sha256sums.asc` | 正式版用 `sha256sums.asc`，`-rc` 现算官方 tarball |
| 移植脚本 | `scripts/prepare-stable-kernel.py` | `scripts/prepare-kernel-port.py` |
| 同步脚本 | `scripts/sync-kernel-stable.sh` | `scripts/sync-kernel-lock.sh` |
| 定时工作流 | `update-kernel-stable.yml` | `update-kernel-mainline.yml` |
| 移植集 | `kernel-ports/7.3`（已验证 7.3.6） | `kernel-ports/7.4`（已在 OpenWrt 集成环境验证 7.4-rc4） |

## 8. `-rc` tarball 的下载问题与解法

kernel.org 只给正式版发布 `sha256sums.asc`，`-rc` 的压缩包是 cgit **按需生成的快照**
（`https://git.kernel.org/torvalds/t/linux-<ver>.tar.gz` → 302 到
`.../snapshot/linux-<ver>.tar.gz`），没有官方校验文件，而且实测会因为缓存被清理而长时间不返回数据
（2026-11-28 当天就出现过一次 `200` + 0 字节）。这会让 `make download` 卡到超时。

两个应对都已落地：

1. **哈希来源**：解析器流式下载快照算 SHA256，算法与结果写进 `kernel-mainline.json`，
   版本不变时用 `--reuse` 复用，不会每天重下 250MB。
2. **下载加速**：实测 GitHub 的 `codeload` tag 归档与 cgit 快照**字节完全一致**
   （7.4-rc4 两边同为 `9f13091e6dd2d3576ad86e0c42ffa76b9993805a3f3a00f06981b242ea48aef9`，
   274,538,718 字节），所以 `build-openwrt.yml` 和 `validate-kernel-7.4.yml` 都会先尝试从
   `https://codeload.github.com/torvalds/linux/tar.gz/refs/tags/v<ver>` 预取到 `dl/`，
   **并逐个用锁里的 SHA256 校验**；校验不过就删掉、让 OpenWrt 回源 cgit。既快又不放低信任标准。

## 9. 7.4-rc4 移植记录（2026-11-28）

| 项 | 结果 |
| --- | --- |
| 有序应用 | 62/62，零 fuzz（`pending` → `hack` → `rockchip`） |
| 移除 | `100-compiler.h-only-include-asm-rwonce.h-for-kernel-code.patch`（7.4 的 `compiler.h` 不再包含 `asm/rwonce.h`，问题本身消失） |
| 重做 | `166`（7.4 已有 `rk3528-mangopi-m28k.dtb`，插入位置改到它前面）、`201`（`usr/gen_init_cpio.c` → `scripts/gen_init_cpio.c`）、`206`（7.4 把 prefix map 收进 `CFLAGS_PREFIX_MAP`）、`721`（`skbuff.c` 的 include 锚点被 `kunit/visibility.h` 挤开） |
| 编译 | `make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- Image dtbs` 与 `modules` 均 rc=0（x86 主机 + GCC 13.3，约 3 分钟） |
| DTS | `rk3528-mangopi-m28c.dtb` 编译通过；`dtbs_check`（`make -C arch/arm64/boot/dts CHECK_DTBS=y W=1 rockchip/rk3528-mangopi-m28c.dtb`）rc=0，仅剩 `rk3528.dtsi` 的 `/soc` unit-name 上游 W=1 告警 |
| binding | `dt_binding_check` 对 `rockchip-thermal.yaml`、`arm/rockchip.yaml`、`gpio-export.yaml` 全部 rc=0（dtschema 2026.9） |
| OpenWrt 集成 | `validate-kernel-7.4.yml` 通过：`make target/linux/compile` + M28C `dtbs_check` + 三个 binding 的 `dt_binding_check`（[run 46152939491](https://github.com/hexos/openwrt-mangguog/actions/runs/46152939491)） |
| 闸门 | `port.json` 的 `validated` 已置真、`unresolved` 为空 → 固件构建放行（`hardware_boot` 仍为 false） |
| 完整固件 | ✅ 7.4-rc4：[run 46188048076](https://github.com/hexos/openwrt-mangguog/actions/runs/46188048076)（SHA256 `4a61e918…f1c`）；7.4-rc5：[run 46412588768](https://github.com/hexos/openwrt-mangguog/actions/runs/46412588768)（SHA256 `7819f6dc…c51a`） |

本地复现这套门禁需要：`gcc-aarch64-linux-gnu`、`dwarves`、`device-tree-compiler`、`bc`、`libelf-dev`，
以及装在虚拟环境里的 `dtschema`（Ubuntu 24.04 的系统 `jsonschema` 是 Debian 包的，pip 直接装会冲突）。

### 9.1 config 必须“没有 NEW 符号”

第一次 CI 跑内核编译时死在 `syncconfig`：

```text
Google-Designed SoC family (ARCH_GOOGLE) [N/y/?] (NEW)
make[7]: *** [scripts/kconfig/Makefile:85: syncconfig] Error 1
```

原因是 `kernel-ports/7.4` 的 config 是 6.18 种子的机械复制，7.4-rc4 新增了一批符号
（`ARCH_GOOGLE`、`CHECK_WX`、`TCP_CONG_ROCCET`、`NET_DSA_TAG_KS8995` …）没有值；
OpenWrt 的 `Kernel/Configure` 只做 `kconfig.pl` 合并、不做 `olddefconfig`，
kbuild 的 `syncconfig` 遇到无值的新符号就直接失败（CI 无法交互回答）。

修法与判据：

1. 复现 CI 的真实上下文：`generic/config-7.4` + `rockchip/armv8/config-7.4` +
   `profiles/m28c/target.config` 里的 `CONFIG_KERNEL_*` 覆盖项（`DEBUG_INFO_REDUCED` 关闭，
   `DEBUG_INFO`、`DEBUG_INFO_BTF`、`DEBUG_INFO_BTF_MODULES`、`BPF_EVENTS`、`CGROUPS`、
   `CGROUP_BPF`、`XDP_SOCKETS` 开启）。
2. `make ARCH=arm64 olddefconfig` 求出该上下文下的完整解，再把结果**折回**两份 config
   （保留原种子里的显式 `# CONFIG_x is not set` 行，新符号按解出来的值补上）。
3. 判据：`make ARCH=arm64 syncconfig` 在同样上下文下 **rc=0 且输出里没有 `(NEW)`**。

7.4-rc4 的结果：`generic/config-7.4` 从 9930 行扩到 9863 个符号行（新增 714 个），
`armv8/config-7.4` 保留 777 个目标相关符号并按 7.4 的真实取值刷新；`syncconfig` 通过。

### 9.2 第三方 kmod 与 apk 的两个 mainline 陷阱

完整固件构建暴露了两个和 `-rc` 内核强相关的问题（run 46169625173）：

**a) 第三方 kmod 用了被删除的内核 API。** Linux 6.15 删除了 `net_device_ops.ndo_do_ioctl`，
qmodem feed 的 Fibocom / Quectel QMI 与 MHI 驱动仍在用：

```text
qmi_wwan_f.c:1771: error: 'const struct net_device_ops' has no member named
    'ndo_do_ioctl'; did you mean 'ndo_eth_ioctl'?
```

`scripts/patch-kmod-abi.sh` 在 feeds 安装后做幂等替换（按 `KERNEL_PATCHVER` 判断，< 6.15 跳过），
7 个文件改完后 `.ko` 能正常编译并 strip。

**b) apk 不接受 `-rc` 内核版本拼出来的 kmod 版本号。** 模块编好后打包失败：

```text
ERROR: info field 'version' has invalid value: package version is invalid
ERROR: failed to create package: package version is invalid
```

OpenWrt 的 `include/kernel.mk` 用 `$(subst -rc,_rc,$(LINUX_VERSION))` 生成 kmod 版本
（`7.4_rc5.1.0-r5`），而 apk 的版本语法不允许 suffix 之后再出现 `.数字`。

现在的处理是在内核版本锁定后运行 `scripts/patch-apk-kernel-version.sh`：仅在 `LINUX_VERSION` 含 `-rc`
时把 `.$(PKG_VERSION)` 改写为 `_$(subst .,_,$(PKG_VERSION))`，得到 `7.4_rc5_1_0-r5`；正式版内核
保持上游写法。脚本幂等，`APK_VERSION_STRICT=1` 时若上游格式变化则失败关闭。
`profiles/m28c/target.config` 已启用 `CONFIG_USE_APK=y`，打包格式为 `.apk`。

### 9.3 mac80211（backports）跟不上 7.x 的无线 API

历史上换成 opkg 后构建又前进了很长一段（run 46179500146，跑到约 70 分钟），最后死在 OpenWrt 自带的
mac80211 包：

```text
net/wireless/core.c:1852: error: too few arguments to function
    'wireless_nlevent_flush'; expected 1, have 0
```

7.x 把 `wireless_nlevent_flush()` 改成 `wireless_nlevent_flush(struct net *net)`；
OpenWrt 用的 backports-7.2 还是无参调用，而 mainline 自己在同一处写的是
`wireless_nlevent_flush(dev_net(dev))`。

- `patches/mac80211/999-wireless-nlevent-flush-netns.patch`：一行补丁，改法与 mainline 一致
- `scripts/patch-mac80211-compat.sh`：内核大版本 ≥ 7 且 profile 含 mac80211 时，把补丁放进
  `package/kernel/mac80211/patches/subsys/`（该目录在 `build/` 之后应用，编号 999 保证最后生效）
- 本地用真实的 backports-7.2 源码 `patch -p1 --dry-run` 验证可应用

### 9.4 漂移检测曾因“找不到内核树”误报（已修）

每週 `track-main.yml` 在「校验 DTS 标签」这一步红过一次（run 46324675406）：

```text
错误: 没有找到已准备的内核源码树
（build_dir/target-*/linux-*/arch/arm64/boot/dts/rockchip）
```

根因：`check-dts-labels.sh` 的自动发现只匹配**旧单级布局**
`build_dir/target-*/linux-<board>_<subtarget>/`，而现代 OpenWrt 把内核解到**两级**：
`build_dir/target-<arch>_<libc>/linux-<board>_<subtarget>/linux-<version>/`。
测试一直用 `KERNEL_DIR` 显式指定路径，所以这个 bug 一直没暴露。

修复：

- `check-dts-labels.sh` 先找两级布局、再回退单级布局；都找不到时报错里列出两种查找路径
- `tests/test-board-support.sh` 补了 3 个用例（两级自动发现、单级自动发现、都没有时的报错内容）
- `track-main.yml`：滚动 main 与移植集基线提交不一致时明确跳过移植集注入并打 notice
  （这本来就是设计行为——移植集是按审计提交验证的，跟滚动 main 永远对不上，
  以前让 `prepare-kernel-port.py` 抛错看起来像故障）

修复后 run 46422051595 全绿：内核编译通过、DTS 标签预检「69 个标签全部在内核树中定义」、
U-Boot 变体编译通过。

### 9.5 同系列的 -rc 可以直接沿用移植集

2026-11-30 kernel.org 把 mainline 推到 7.4-rc5，每日工作流自动提交锁文件后触发了完整构建
（[run 46412588768](https://github.com/hexos/openwrt-mangguog/actions/runs/46412588768)）：
62 个补丁在 7.4-rc5 上仍按序零 fuzz 应用，固件正常产出（47.8 MB，
SHA256 `7819f6dc…ec51a`）。这说明同系列的 -rc 之间补丁通常无需改动，但 `dtbs_check`
不会在固件构建里跑，需要证据时仍应手动跑一次 `validate-kernel-7.4.yml`。

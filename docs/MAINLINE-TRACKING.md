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
| 移植集 | `kernel-ports/7.3`（已验证 7.3.6） | `kernel-ports/7.4`（机械复制，未验证） |

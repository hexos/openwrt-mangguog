# 目标树补丁目录（可选）

这里放需要直接打到 **OpenWrt 源码树**（不是内核源码树）的补丁，由
`scripts/stage-kernel-patches.sh` 用 `patch -d "$OPENWRT_DIR" -p1` 依次应用。

典型用途：

- 修改 `target/linux/rockchip/` 下的 Makefile / 配置 / base-files
- 修改 `package/` 下的包定义

## 当前状态

**空目录，没有补丁。** 原先前的 M28C 风扇曲线补丁已经并入
`board/m28c/kernel/base/dts/rk3528-mangopi-m28c.dts`（板级数据放在板级目录，
不再以补丁形式存在），因此这里不需要任何补丁就能编译。

保留目录与脚本逻辑，是为了将来确实需要"改源码树里已有文件"时有个明确位置，
而不必再改工作流。

## 与内核版本的关系

本目录的补丁与内核版本无关（文件名不按版本分），因此 `openwrt main` 换内核时
不会失效；万一某个补丁只适用于特定内核，请在补丁里写明，并考虑改放到
`patches/kernel/generic/`（那里会按 `KERNEL_PATCHVER` 选目录）。

# backport（7.3 移植无 backport 补丁）

本移植集不包含 backport 补丁，原因有二：

1. OpenWrt `target/linux/generic/backport-6.18/` 共 236 个补丁，其中 223 个
   来源于 v6.19 / v7.0 / v7.1 / v7.2 / v7.3，这些内容已经原生并入 7.3.6
   内核，无需再 backport。

2. 其余 13 个来源于 v7.4 / v7.5 的补丁，均为 net-phy / net-usb / net-dsa /
   net-sfp / mmc-sdio 的边缘驱动增强（RTL8261、MXL86211C、lan78xx、
   smsc95xx、rtl8365mb、SDIO UHS 重试、SFP XGSPON 等），属于
   "outside minimal M28C scope"，本最小移植有意不纳入。

因此本目录有意保持为空；它的存在本身即是对
`scripts/prepare-kernel-port.py`「backport/pending/hack/rockchip 四目录必须
显式存在」校验的声明（避免被当作静默遗漏）。本文件仅作占位（git 不跟踪
空目录），不会被当作补丁应用。

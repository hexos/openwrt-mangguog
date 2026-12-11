# 本地 OpenWrt 软件包

从 87-7.3 移植并适配 M28C（RK3528）的插件：
`fancontrol` + `luci-app-fancontrol` + `luci-app-m28c-temp`。
板级 DTS 里的内核 fan cooling-map 已移除，`pwm1` 由用户态 fancontrol 独占控制。

把本地 OpenWrt 软件包源码目录放在这里：

```text
local-packages/
  luci-app-example/
    Makefile
    root/
```

在 CI 编译过程中，每个目录都会在生成 .config 之前被复制到 `package/local/<名称>`。

然后你需要把软件包名称添加到 `profiles/m28c/packages.txt`，或者填写到 GitHub Actions 工作流的 `extra_packages` 输入框中。

目录里如果有 `.disabled` 文件，`scripts/prepare-packages.sh` 会跳过它（用于保留但暂不编译的包）。

## 当前内容

| 目录 | 说明 |
| --- | --- |
| `aic8800/` | AIC8800 SDIO Wi-Fi 驱动（`kmod-aic8800-sdio` + 固件包）。**上游 openwrt/openwrt 没有这个包**，从 ImmortalWrt `package/kernel/aic8800` 移植而来，Makefile 与 `patches/` 基本保留原始内容；额外加了一个 `090-build-relax-werror.patch`，用于在上游内核开启 `-Werror` 时放宽厂商驱动的告警。 |
| `smartdns-prebuilt/` | SmartDNS 预编译包，`scripts/update-smartdns-prebuilt.sh` 会跟随上游 release 更新版本与哈希。 |
| `mt5700webui-openwrt-server-main/` | 旧版 MT5700 AT WebServer / WebUI，带 `.disabled`，默认不编译。 |

关闭 Wi-Fi 驱动：在工作流 `extra_packages` 里填 `-kmod-aic8800-sdio`，或从 `profiles/m28c/packages.txt` 删掉该行。

# backport（7.4 移植集）

本目录有意保持为空，只作为“四类补丁目录必须显式存在”的占位（git 不跟踪空目录）。

kernel-ports/7.3 已经论证过：OpenWrt `backport-6.18` 的 236 个补丁里 223 个已进入 v7.3，其余 13 个属于 minimal M28C 范围外的边缘驱动增强，因此 7.3 移植集不收录 backport。

7.4-rc4 是 mainline 的 -rc 版本，backport 的取舍还没重新评估；在真正重做移植集之前，这里保持为空是唯一诚实的做法。

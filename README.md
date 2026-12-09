# PA-220 固件：OpenWrt + U-Boot

![PA-220 运行 OpenWrt](docs/images/device-front.png)

本仓库给 **Palo Alto Networks PA-220** 防火墙（Cavium/Marvell OCTEON III CN7130，4 核 MIPS64，32 GB eMMC）提供 OpenWrt 固件。

- 新的 U-Boot（带网页界面）
- OpenWrt 25.12.6（内核 6.12）移植
- CI 自动构建和发布

OpenWrt 部分建立在 [IronDemiGod/pa220-openwrt](https://github.com/IronDemiGod/pa220-openwrt) 的移植之上（固定在 [sdzbzyh/pa220-openwrt@801717ba](https://github.com/sdzbzyh/pa220-openwrt/tree/801717ba)），本仓库是叠加在上面的一层修改（`openwrt/`）。

> ⚠️ 刷机会替换厂商的引导程序和系统，PA-220 的授权、保修和 PAN-OS 都可能受影响。所有操作风险自负。动手前请先读完 [安装说明](docs/INSTALL.md) 里的注意事项。

## 下载

在 [Releases](../../releases) 页面：

| 文件 | 用途 |
|---|---|
| `pa220-u-boot-v34d` → `u-boot-octeon_pa220.bin` | U-Boot（写入 SPI 闪存） |
| `pa220-openwrt-rN` → `…-initramfs-kernel.bin` | 内存里运行的 OpenWrt，用于安装和救援，不写任何东西 |
| `pa220-openwrt-rN` → `…-targz-sysupgrade.tar` | 安装到 eMMC 和以后升级用的镜像 |
| `pa220-openwrt-rN` → `pa220-openwrt-rN-kmods.tar.gz` | 这次构建的全部内核模块（离线包，可选） |
| `pa220-openwrt-rN-kmods-a/b/c/d` | 内核模块软件源，镜像里已经写好地址，不用下载 |

每个 release 附带 `sha256sums`。同一个 rN 的 CI 自动核对报告在 [`records/verify/`](records/verify/)，构建记录在 [`records/builds/`](records/builds/)。

注意：`…-squashfs-sysupgrade.tar` 不能用于 PA-220 的 eMMC，请用 `targz`。

## 功能一览

| | 内容 |
|---|---|
| 网口 | 8 个前面板口（`eth1`–`eth8`，QSGMII + Marvell 88E1680）和 MGT 口全部可用；QSGMII 链路开机自动检查并复位（照 PAN-OS 的做法）；网口插拔用中断即时响应 |
| 转发加速 | OCTEON 网卡驱动加了路由/NAT 快速路径（nftables flowtable 硬件卸载接口）和桥接快速路径；`ethtool -S` 统计 |
| 硬件加密 | AES/GHASH/MD5/SHA1/SHA256/SHA512 走 CPU 的加密协处理器；`/dev/crypto` 和 OpenSSL devcrypto 引擎默认打开；硬件随机数 |
| 传感器 | 10 路电压、两路电源状态、CPU 和板上 3 个温度；LuCI 页面显示 |
| 温度保护 | 温度过高时按级别降低 CPU 功耗上限（`pa220-thermal`） |
| 安装方式 | 按 eMMC 的实际内容适配：可以保留 PAN-OS（OpenWrt 装在 p3），也可以整盘安装；升级（sysupgrade）只写 OpenWrt 自己的分区 |
| 启动管理 | LuCI 里可以查看分区、切换启动方式、一次性进入 U-Boot 网页或启动备份内核 |
| 中文 | LuCI 默认简体中文，PA-220 专属页面也有中文 |
| 软件源 | OpenWrt 官方源；本次构建的全部内核模块（4 个 release）；可选 ImmortalWrt 源；GitHub 下载代理、局域网/离线模块源；升级后自动重装之前装过的软件包 |
| 时区 | 默认按公网 IP 自动设置时区 |
| 指示灯 | 网口灯的显示方式可在 LuCI 里设置 |

详细的硬件说明见 [docs/HARDWARE.md](docs/HARDWARE.md)。

## 截图

| | |
|---|---|
| ![LuCI 概览](docs/images/luci-overview.png) | ![电压与电源](docs/images/luci-sensors.png) |
| 状态 → 概览 | 状态 → 电压与电源 |
| ![PA-220 启动管理](docs/images/luci-boot.png) | ![U-Boot 网页](docs/images/uboot-sysinfo.png) |
| 系统 → PA-220 启动管理 | U-Boot 网页界面 |

更多页面见 [docs/LUCI.md](docs/LUCI.md) 和 [docs/UBOOT.md](docs/UBOOT.md)。

## 文档

| 文档 | 内容 |
|---|---|
| [docs/INSTALL.md](docs/INSTALL.md) | 首次安装（从原厂系统开始）、已有本 U-Boot 时的安装、升级、救援 |
| [docs/UBOOT.md](docs/UBOOT.md) | U-Boot v34d：网页界面各页面、一次性启动、救砖 |
| [docs/LUCI.md](docs/LUCI.md) | OpenWrt 里 PA-220 专属的 LuCI 页面 |
| [docs/COMMANDS.md](docs/COMMANDS.md) | 命令行工具 `pa220-*` |
| [docs/HARDWARE.md](docs/HARDWARE.md) | 支持的硬件、已知限制 |
| [docs/BUILD.md](docs/BUILD.md) | 构建（CI 和本地）、发布编号、自动核对 |
| [openwrt/README.md](openwrt/README.md) | OpenWrt 覆盖层的开发说明（每个改动的位置和原理） |

## 默认地址和密码

| 场景 | 地址 | 账号 |
|---|---|---|
| U-Boot 网页 | http://192.168.1.1 （电脑设成 192.168.1.10/24） | 无 |
| OpenWrt，前面板 1–8 口（lan） | http://192.168.1.2 | `root`，首次登录后请设置密码 |
| OpenWrt，MGT 口 | http://192.168.2.1 （MGT 口有 DHCP） | 同上 |
| 内存里运行的 OpenWrt（initramfs） | 同上 | `root` / `password` |
| 串口 | 115200 8N1（原厂引导阶段是 9600） | |

## 许可

GPL-2.0，见 [LICENSE](LICENSE)。OpenWrt、Linux 和 U-Boot 各自遵循其原有许可。Palo Alto Networks 和 PA-220 是其所有者的商标，本项目与其没有关系。

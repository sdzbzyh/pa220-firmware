# 硬件支持

本页的硬件信息来自原厂系统（PAN-OS 10.2）的驱动和库的逆向分析，以及在一台 PA-220 上的实测。

## 概况

| 部件 | 型号 | OpenWrt 里 |
|---|---|---|
| CPU | Cavium OCTEON III CN7130-AAP，4 核 MIPS64r2，带加密协处理器和 HFA | 4 核都用；加密协处理器见下文 |
| 内存 | 8 GiB | 全部可用 |
| eMMC | 约 29.6 GB，HS 52 MHz | 系统盘。boot0/boot1/RPMB 不用 |
| SPI 闪存 | 16 MiB，原厂启动阶段 + 原厂 U-Boot + 本项目 U-Boot + 环境变量 | 整片只读，环境变量两份可写（`fw_printenv`/`fw_setenv`） |
| 前面板 1–8 口 | 2 路 QSGMII → Marvell 88E1680（8 口千兆 PHY） | `eth1`–`eth8`，默认一个网桥 `lan` |
| MGT 口 | RGMII 千兆口 | `mgt` |
| USB | 2 个 xHCI 控制器 | U 盘自动挂载（不挂 eMMC 上的分区） |
| 电压监测 | MAX1139 @ I2C 0x35 | 10 路电压 |
| 温度 | TMP421 @ 0x4c（CPU 远端二极管），LM75 @ 0x48、0x49 | 4 个温度 |
| CPLD | 0x1b040000 | 电源状态、PHY 复位、指示灯 |
| 指示灯 | 前面板 HA/ALM/STAT/TEMP，每个网口两个 | 全部可设置 |
| RTC | DS1338 | NTP 同步后回写 |

## 本项目加的硬件支持

| 编号 | 功能 | 说明 |
|---|---|---|
| 963 | QSGMII lane lock | 这台机器每次冷启动 QSGMII link 1 的 lane 0 第一次都锁不上，PAN-OS 会复位一次。本项目照做：开机约 5 秒后检查两条链路 4 个 lane 的锁定，没锁上就复位那条链路的接收端，最多 3 次。同时照 PAN-OS 给每个 88E1680 写入勘误寄存器 |
| 964 | 网口灯默认值 | 右灯默认“闪：有数据” |
| 965 | CPU 功耗上限 | 把 CN7130 每个核的功耗上限（PowThrottle）放到 sysfs，`pa220-thermal` 用它做温度保护 |
| 966 | 路由/NAT 快速路径 | OCTEON 网卡驱动支持 nftables flowtable 硬件卸载接口：已建立的连接在驱动里直接改写转发，不进 Linux 协议栈。还有桥接快速路径 |
| 967 | `ethtool -S` | 每口的收发、错误、丢包统计 |
| 968 | 网口中断 | 88E1680 的中断线接在 GPIO 6（8 口共用）。插拔网线立即响应；原来的 1 秒轮询保留作后备 |
| — | 电压、电源 | MAX1139 内核驱动（OpenWrt 原来没有这个包）、`pa220-sensors`、LuCI 页面 |
| — | LM75 | 设备树加了 0x48、0x49 两个温度传感器 |
| — | 硬件加密给用户态 | `kmod-cryptodev` + OpenSSL devcrypto 引擎（默认开） |

原作者的移植已经做了：设备树、网口和 PHY 初始化、TMP421、指示灯、内核里的 AES/GHASH 协处理器驱动等。

## 已知限制

| 项 | 情况 |
|---|---|
| 报文处理单元（PKO/PIP/SSO） | 用的是主线内核 staging 里的 `octeon-ethernet` 驱动。硬件 QoS 调度、TSO、POW 方式的收包都没有做 |
| HFA（正则匹配引擎）、RAID/XOR 引擎 | 芯片里有，Linux 没有驱动，PAN-OS 用的是私有模块，不做 |
| WireGuard | 用 ChaCha20，协处理器帮不上忙（协处理器做 AES） |
| AES-GCM | 内核里有 GHASH 加速；OpenSSL 引擎不提供 GCM |
| 第二条 I2C 总线 | PA-220 上是空的（扫描确认）。PAN-OS 代码里那里的 I/O 扩展器只在加固型 PA-220R 上有 |
| eMMC boot0/boot1 | 不用 |
| 风扇 | PA-220 是无风扇设计 |

## 内核模块

镜像用 `CONFIG_ALL_KMODS=y` 构建：OpenWrt 的所有内核模块都编译，放在每个版本自己的 4 个 release（`pa220-openwrt-rN-kmods-a/b/c/d`）里作为 apk 软件源，镜像里已经写好地址。内核是改过的，vermagic 属于这一次构建，所以只能用同一个 rN 的模块，OpenWrt 官方的内核模块装不上。

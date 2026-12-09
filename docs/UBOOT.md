# U-Boot v34d

本项目的 U-Boot 基于 Cavium OCTEON SDK 的 U-Boot 2013.07，加入了网页界面（移植自 uBootKit 的页面）和 PA-220 的启动支持。它写在 SPI 闪存的 `0x250000` 处，由原厂的启动阶段加载；原厂的启动阶段和原厂 U-Boot 都保留，本项目的 U-Boot 损坏时原厂 U-Boot 会接管。

| | |
|---|---|
| 文件 | `u-boot-octeon_pa220.bin`（release `pa220-u-boot-v34d`，本仓库 `u-boot/`） |
| 大小 | 1,605,288 字节（0x187ea8），SPI 窗口 0x200000 |
| sha256 | `fee03e0eb62c1d08c2de54f7fba9a9f98a4f1786ef91b9094f690ba9ec1d85d2` |
| crc32 | `9bb69527` |
| 启动横幅 | `U-Boot 2013.07 (Build time: Dec 06 2026 - 07:51:07)` |
| 串口 | 115200 8N1 |
| 网页 | http://192.168.1.1 （MGT 口；电脑 192.168.1.10/24；U-Boot 网页运行时会给电脑分配地址，范围 .100–.107） |

第一次写入见 [INSTALL.md 路线 A](INSTALL.md#路线-a从原厂系统开始第一次装)。

## 进入网页界面

- 开机倒计时内在串口按任意键，网页服务随命令行一起启动；
- 或者在 OpenWrt 里：LuCI → 系统 → PA-220 启动管理 →“重启进入 U-Boot 网页界面”（命令行 `pa220-boot once web; reboot`）。

## 页面

| 菜单 | 页面 | 用途 |
|---|---|---|
| 概览 | 系统信息 | U-Boot 版本和硬件信息 |
| 概览 | 系统日志 | U-Boot 的输出，和串口上看到的一样 |
| 更新 | 固件更新 | 往 eMMC 写镜像。装 OpenWrt 推荐用“Initramfs 启动”加 `pa220-install`，它会按磁盘情况判断 |
| 更新 | U-Boot 更新 | 更新 SPI 里的本项目 U-Boot：只写 0x250000 起的窗口，写完读回核对 crc32 |
| 更新 | Initramfs 启动 | 上传 `…-initramfs-kernel.bin`，在内存里启动，不写任何东西 |
| 更新 | 启动管理 | 选择从哪个分区、用哪个内核启动；显示每个分区的内容 |
| 系统 | 主题设置 | 语言（中文/英文）、主题 |
| 系统 | 网络设置 | U-Boot 自己的 IP、掩码、TFTP 服务器 |
| 系统 | MAC 管理 | 查看 MAC。**修改会写板卡 EEPROM**，不需要就不要改 |
| 系统 | 环境变量 | 查看和修改允许修改的变量（其他变量拒绝修改，串口打一行原因） |
| 系统 | 闪存备份 | 下载 SPI 闪存、eMMC 整盘或单个分区的备份（只读） |
| 系统 | 网页终端 | 在网页上执行 U-Boot 命令 |

![系统信息](images/uboot-sysinfo.png)

![U-Boot 更新](images/uboot-update.png)

![Initramfs 启动](images/uboot-initramfs.png)

![启动管理](images/uboot-boot.png)

![闪存备份](images/uboot-backup.png)

## 一次性启动（`pa220_once`）

U-Boot 在倒计时开始前检查环境变量 `pa220_once`：**先删除并保存，再执行**，所以一个请求只生效一次，不会反复重启。只接受两种值，值不会被当作命令执行：

| 值 | 作用 |
|---|---|
| `web` | 跳过自动启动，停在命令行，网页服务启动 |
| `bak1` … `bak9` | 用分区 N 里的备份内核 `/boot/vmlinux.oct3-mp.bak` 启动一次；失败时回到正常倒计时 |

其他值打印 `unknown request, ignored` 后照常启动。OpenWrt 里由 `pa220-boot once web|bak` 或 LuCI 的启动管理页写入。`bootdelay=-1` 时请求留到下一次正常启动。

## 启动命令

OpenWrt 安装后的 `bootcmd`（`pa220-install` 写入，LuCI 启动管理页可切换）：

```
ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp || ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp.bak; bootoctlinux 0x21000000 numcores=4 endbootargs
```

另一种是 `pa220boot mmc 0:N`：加载内核后在内存里把内核命令行的 `root=` 改成实际分区，同样会退回 `.bak`。

## 救砖

本项目的 U-Boot 损坏时，原厂 U-Boot 以 9600 波特接管。按 [INSTALL.md](INSTALL.md) 的 A2–A3 重新写入即可。还能进本项目 U-Boot 命令行时也可以手动写：

```
usb start
fatload usb 0:1 0x20000000 u-boot-octeon_pa220.bin
sf probe
sf erase 0x250000 0x200000
sf write 0x20000000 0x250000 ${filesize}
sf read 0x23000000 0x250000 ${filesize}
crc32 0x23000000 ${filesize}
```

crc32 应为 `9bb69527`。不一致就不要重启，重做 `sf erase` 和 `sf write`。

## 源码

U-Boot 的源码和构建在本项目的开发仓库里，暂未放进本仓库。

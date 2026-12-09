# 安装、升级和救援

- [注意事项](#注意事项)
- [需要的东西](#需要的东西)
- [路线 A：从原厂系统开始（第一次装）](#路线-a从原厂系统开始第一次装)
- [路线 B：已经有本项目的 U-Boot](#路线-b已经有本项目的-u-boot)
- [升级](#升级)
- [救援](#救援)
- [保留 PAN-OS 时要知道的事](#保留-pan-os-时要知道的事)

## 注意事项

- **全程开着串口并保存记录。** 出问题时串口原文是唯一的线索。
- **不要写板卡的 EEPROM。** 里面是序列号和 MAC。OpenWrt 里不要用 `i2cset`，也不要用 `i2cdetect`（它会发写命令探测）。U-Boot 的 MAC 管理页会写 EEPROM，不需要改 MAC 就不要用。
- **不要用 `cpld write`。**
- 每一步写入前先核对文件的 sha256（release 里有 `sha256sums`）。
- 遇到本文没写到的错误：先停下，不要断电，把串口输出保存下来。

## 需要的东西

- **串口线**：RJ45 console 线或 micro-USB 口。终端软件（PuTTY、Tera Term、minicom 等）设为 8N1、无流控。原厂引导程序用 9600，本项目的 U-Boot 和 OpenWrt 用 115200。
- **一台电脑**：IP 设成 `192.168.1.10/24`，开一个 TFTP 服务（Windows 用 Tftpd64，Linux 用 `tftpd-hpa`），把下载的文件放进它的根目录。Windows 防火墙要放行 UDP 69。
- **网线**：U-Boot 网页和 TFTP 用 MGT 口；OpenWrt 装好后前面板 1–8 口是 lan。
- **文件**（[Releases](../../../releases)）：
  - `u-boot-octeon_pa220.bin`（release `pa220-u-boot-v34d`）：1,605,288 字节，sha256 `fee03e0eb62c1d08c2de54f7fba9a9f98a4f1786ef91b9094f690ba9ec1d85d2`，crc32 `9bb69527`
  - `openwrt-octeon-generic-pan_pa-220-initramfs-kernel.bin`（最新的 `pa220-openwrt-rN`）
  - `openwrt-octeon-generic-pan_pa-220-targz-sysupgrade.tar`（同一个 rN）

  文件名不要改。`pa220-install` 默认按这个名字从 TFTP 取镜像。

## 路线 A：从原厂系统开始（第一次装）

PA-220 的原厂引导程序不给命令行，要先想办法拿到它的命令行，再把本项目的 U-Boot 写进 SPI 闪存。拿命令行和备份这两段，按原作者的文档做，这里只写不同的地方。

![串口连接](images/install-serial.png)

### A1. 拿到原厂 U-Boot 命令行

按 [IronDemiGod/pa220-openwrt 的 INSTALLATION.md](https://github.com/IronDemiGod/pa220-openwrt/blob/main/docs/INSTALLATION.md) 的 **Part 1**（第 1–6 步）做：进维护模式，在 Disk Image → Advanced 里把 `maint` 组件 bootstrap 到当前 ACTIVE 的系统分区，重启后停在 `Kingfisher(ram) (mp)#`。

- 这一步会**格式化 PAN-OS 当前 ACTIVE 的系统分区**（sysroot0 = p2 或 sysroot1 = p3）。PAN-OS 的另一个槽、配置、日志分区都还在。
- 维护模式里**只按文档里的那几个按钮**。Factory Reset、Reinstall、Bootloader Recovery 都不要按。

### A2. 从内存启动一个 U-Boot，做备份

按原作者文档的第 7–11 步：在 `Kingfisher(ram) (mp)#` 下用 TFTP 加载**原作者 release 里的** `u-boot-octeon_pa220.bin`，`go` 启动（它只在内存里运行，不写任何东西），再用 RAM 里的 OpenWrt 备份 SPI 闪存和整个 eMMC。

- 原作者文档用的是 192.168.2.x 网段，照它的写法就行。
- **备份强烈建议做。** 以后想回到 PAN-OS，只能靠这两份备份。备份文件里有设备序列号和 MAC，不要公开。

### A3. 写入本项目的 U-Boot v34d

还是按原作者文档第 12 步的做法：回到 `Kingfisher(ram) (mp)#`，再从内存启动原作者的 U-Boot（115200），确认片选：

```
cpld read d
```

必须是 `Reg d = 0x31`（主 SPI 芯片），不是就**停下**。

然后加载并写入**本项目**的 `u-boot-octeon_pa220.bin`。和原作者文档唯一的区别是擦除长度：本项目的 U-Boot 比较大，擦写窗口是 `0x250000`–`0x44ffff`（0x200000 字节）。这段在原厂 SPI 里是空的（全 0xFF），原厂的启动阶段（0x0–0x7ffff）、原厂 U-Boot（0x100000）和环境变量（0xe00000）都不碰。

```
setenv ipaddr 192.168.2.2
setenv serverip 192.168.2.10
tftpboot 0x21000000 u-boot-octeon_pa220.bin
sf probe
sf erase 0x250000 0x200000
sf write 0x21000000 0x250000 ${filesize}
sf read 0x22000000 0x250000 ${filesize}
cmp.b 0x21000000 0x22000000 ${filesize}
```

- `tftpboot` 应显示 `Bytes transferred = 1605288`。不是这个数就不要往下做。
- 最后一行应显示 `Total of 1605288 byte(s) were the same`。不一致就**不要断电**，重做 `sf erase` 和 `sf write` 两行。
- 不要输入其他偏移。

### A4. 第一次启动本项目的 U-Boot

拔电再插上，终端用 115200。开头几秒的乱码是原厂启动阶段用 9600 打出来的，正常。应看到：

```
U-Boot 2013.07 (Build time: Dec 06 2026 - 07:51:07)
```

倒计时内按任意键停住，然后保存一次环境变量：

```
saveenv
```

电脑 IP 改成 `192.168.1.10/24`，网线接 MGT 口，浏览器打开 http://192.168.1.1 应看到 U-Boot 网页。接下来按路线 B 的 B2 做。

![U-Boot 网页首页](images/uboot-sysinfo.png)

## 路线 B：已经有本项目的 U-Boot

### B1. （需要时）更新 U-Boot

U-Boot 网页 → **更新 → U-Boot 更新** → 选 `u-boot-octeon_pa220.bin` → 更新。串口应出现 `[web] uboot written: 1605288 bytes … verified crc=9bb69527`。核对通过后再重启。

![U-Boot 更新页](images/uboot-update.png)

### B2. 在内存里启动 OpenWrt

U-Boot 网页 → **更新 → Initramfs 启动** → 上传 `…-initramfs-kernel.bin` → 启动。这一步不写任何东西，断电就没了。

![Initramfs 启动页](images/uboot-initramfs.png)

约 1 分钟后，在串口按回车得到 `root@OpenWrt:~#`。也可以用 ssh 登录（`root` / `password`）：从前面板 1–8 口是 192.168.1.2，从 MGT 口是 192.168.2.1。

### B3. 看安装计划，再安装

先只看，不写：

```
pa220-install --plan
```

它会列出 eMMC 上每个分区的内容（PAN-OS、ext4 标签、空分区……）和打算怎么装：

| 磁盘情况 | 默认做法 |
|---|---|
| 已经有 OpenWrt（标签 `rootfs` 的 ext4） | 原地重装到那个分区，旧内核留作 `.bak` |
| 只有一个空分区（≥ 256 MiB） | 装到这个分区 |
| 都不是（例如刚做完 A1） | 不自动选，给出建议 |

需要自己指定时：

- `--part 3`：装到 p3（PAN-OS 的 `sysroot1`），保留其余所有分区。要输入 `ERASE p3` 确认。
- `--whole-disk`：重新分区，p1 放 OpenWrt（默认 2 GiB，`--root-size` 可改），p2 是数据分区（挂到 `/mnt/data`）。**PAN-OS 全部清除**。要输入 `WIPE` 确认。

确认计划没问题后安装。镜像从电脑的 TFTP 取，可以顺带恢复一份 LuCI 备份：

```
pa220-install 192.168.1.10
pa220-install 192.168.1.10 backup-OpenWrt.tar.gz      # 同时恢复设置
pa220-install --part 3 192.168.1.10                   # 指定 p3
```

装完后它会把 U-Boot 的 `bootcmd` 指向新分区并读回核对（读不回时打印出要在 U-Boot 里执行的命令）。然后 `reboot`。

### B4. 第一次从 eMMC 启动

- 浏览器打开 http://192.168.1.2 （1–8 口）或 http://192.168.2.1 （MGT 口），用户 `root`，**先设置密码**（系统 → 管理权）。
- 前面板 1–8 口默认是一个网桥 `lan`，网关和 DNS 指向 192.168.1.1（假设前面有一台路由器），lan 上不开 DHCP。MGT 口有 DHCP，只能访问设备本身。按自己的用法在 网络 → 接口 里改。
- 运行一次自检，应全部 `ok`：

```
pa220-check
```

![pa220-check 输出](images/cli-pa220-check.png)

## 升级

LuCI → 系统 → 备份/升级 → **刷写新的固件**，选新版本的 `…-targz-sysupgrade.tar`，勾选保留配置。也可以在命令行：

```
sysupgrade -v /tmp/openwrt-octeon-generic-pan_pa-220-targz-sysupgrade.tar
```

- 升级只改写 OpenWrt 所在的分区，PAN-OS 和数据分区不动。旧内核会留作 `/boot/vmlinux.oct3-mp.bak`。
- 每个版本的内核模块只能用那个版本自己的模块源（镜像里已经写好）。升级前用 apk 装过的软件包会在升级后自动重装（`pa220-pkgrestore`，需要能上网，或者设置了本地模块源）。
- 不要用 `…-squashfs-sysupgrade.tar`。

## 救援

| 情况 | 办法 |
|---|---|
| 新内核起不来 | `bootcmd` 加载失败时会自动改用 `.bak`。也可以在 LuCI 的“PA-220 启动管理”里点“用备份内核重启”，或在 U-Boot 命令行 `pa220boot mmc 0:3 /boot/vmlinux.oct3-mp.bak`（3 换成实际分区号） |
| OpenWrt 坏了 | U-Boot 网页 → Initramfs 启动，再按 B3 重装（会原地重装，可恢复备份） |
| 想进 U-Boot 网页 | 开机倒计时内按键，或 LuCI“PA-220 启动管理”→“重启进入 U-Boot 网页界面” |
| 本项目的 U-Boot 坏了 | 原厂 U-Boot 会接管（9600 波特，找不到内核时停在 `Kingfisher(ram) (mp)#`），按 A2–A3 重新写入 |
| 回到 PAN-OS | 用 A2 的备份写回 SPI 和 eMMC（原作者的 [RECOVERY.md](https://github.com/IronDemiGod/pa220-openwrt/blob/main/docs/RECOVERY.md)） |

## 保留 PAN-OS 时要知道的事

OpenWrt 装在 p3、PAN-OS 还留在 p2 时：

1. **不要启动 PAN-OS**，不要在 U-Boot 启动管理里选 p2 保存，也不要手动从 p2 启动。用非原厂参数从非 ACTIVE 槽启动 PAN-OS，曾经导致要恢复出厂才能修好。
2. **不要在 PAN-OS 里升级或恢复出厂。** PAN-OS 的升级会写“另一个”系统槽，也就是 OpenWrt 所在的 p3。
3. **不要在 PAN-OS 里升级引导程序。** 它的 U-Boot 安装脚本会擦除 SPI 0x0–0x300000，包括本项目 U-Boot 所在的区域。
4. U-Boot 环境变量在 SPI 0xe00000/0xe10000，落在 PAN-OS 认为的 `maint` 区里（这台机器上那里本来是空的）。如果 PAN-OS 写了这段，环境变量会丢失，U-Boot 用默认值（默认仍从 p3 启动），自定义的 IP、bootcmd 要重新设置。

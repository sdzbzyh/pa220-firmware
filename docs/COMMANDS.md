# 命令行工具

镜像里带的 `pa220-*` 命令。都可以通过 ssh 或串口运行，没有参数时大多只显示状态、不改任何东西。

| 命令 | 作用 |
|---|---|
| `pa220-check` | **自检**：这台机器上每个内核补丁和功能是否真的在工作。只读。`-q` 只显示失败项 |
| `pa220-install` | 安装器（在 initramfs 里运行），见 [INSTALL.md](INSTALL.md#b3-看安装计划再安装) |
| `pa220-boot` | U-Boot 启动设置 |
| `pa220-sensors` | 电压、电源、温度、QSGMII lane lock。只读 |
| `pa220-thermal` | 温度保护（服务），过热时降低 CPU 功耗上限 |
| `pa220-crypto` | 加密协处理器给用户态用（`/dev/crypto`、OpenSSL 引擎） |
| `pa220-octeon` | CN7130 片上单元（加密、HFA、RAID、L2 等）的熔丝信息。只读 |
| `pa220-feeds` | 软件源设置（代理、本地模块源、ImmortalWrt） |
| `pa220-pkgrestore` | 系统升级后自动重装之前装过的软件包 |
| `pa220-tz` | 按网络自动设置时区 |
| `pa220-net` | 网卡快速路径的状态和计数（LuCI“PA-220 性能”页用） |

## pa220-check

```
root@OpenWrt:~# pa220-check
## firmware
ok   build: sdzbzyh PA-220 OpenWrt layer: … author: 801717ba
## ports (963 QSGMII, 967 ethtool -S)
ok   9 OCTEON ports: eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8 mgt
ok   963: QSGMII lanes locked (link0=locked,resets:0 link1=locked,resets:0)
     968: link interrupt: on irq 28 interrupts 7 events 43 spurious 0
…
pa220-check: 19 ok, 0 failed
```

报问题时请附上它的完整输出。

## pa220-boot

```
pa220-boot status              # JSON：分区表、当前分区、bootcmd、U-Boot 版本
pa220-boot default kernel      # bootcmd = ext4load pN:/boot/vmlinux.oct3-mp（失败退回 .bak）
pa220-boot default pa220boot   # bootcmd = pa220boot mmc 0:N
pa220-boot once web            # 下次启动停在 U-Boot，网页界面打开
pa220-boot once bak            # 下次启动用 vmlinux.oct3-mp.bak
pa220-boot once-clear          # 取消还没生效的一次性请求
```

N 是当前 OpenWrt 所在的分区。写入前要求 U-Boot 环境变量能无 CRC 错误地读回，写入后再读回核对。`once` 需要 U-Boot v34d。

## pa220-sensors

```
pa220-sensors            # 表格
pa220-sensors --tsv      # 每行一个读数，给 LuCI 用
```

## pa220-thermal

```
pa220-thermal status     # 温度、当前级别、每个核的功耗上限
pa220-thermal once       # 测一次、调整一次
pa220-thermal restore    # 所有核恢复默认上限
```

设置在 `/etc/config/pa220` 的 `thermal` 段：

| 选项 | 默认 | 含义 |
|---|---|---|
| `enabled` | `1` | 开关 |
| `levels` | `90:80 95:60 100:50` | `温度°C:功耗上限占出厂上限的 %`，从低到高 |
| `hyst` | `5` | 降到某级温度以下多少度才退出这一级 |
| `interval` | `10` | 测量间隔（秒） |

阈值参照 PAN-OS（80/90 °C 告警，95/100 °C），比它的告警高一档：正常使用（远低于 80 °C）不会限速。

## pa220-crypto

```
pa220-crypto status       # 内核驱动、/dev/crypto、OpenSSL 引擎
pa220-crypto bench [秒]   # OpenSSL AES 速度：C 代码对比协处理器
pa220-crypto engine on    # OpenSSL 的 AES-CBC/CTR 交给协处理器（默认）
pa220-crypto engine off   # OpenSSL 用 C 代码
```

内核自己的 AES/GHASH/MD5/SHA 一直走协处理器（IPsec 等）。OpenSSL 走 `/dev/crypto` 每次操作要一次系统调用，大块数据快很多（AES-128-CBC 16 KiB：约 266 MB/s，C 代码约 25 MB/s），小包反而慢（16 字节：3.7 MB/s，C 代码 17.5 MB/s）。AES-GCM 不经过引擎。选择在升级后保留。

## pa220-feeds

```
pa220-feeds                          # 当前设置和软件源列表
pa220-feeds help                     # 哪些源能用、为什么
pa220-feeds proxy list               # 内置的 GitHub 代理
pa220-feeds proxy <off|名字|URL>     # 内核模块源走代理
pa220-feeds kmods-local <目录|URL|off>
pa220-feeds import pa220-openwrt-rN-kmods.tar.gz   # 离线模块包
pa220-feeds enable|disable immortalwrt
pa220-feeds test                     # 直连和每个代理的下载测试
```

代理只转发下载：apk 仍然校验 `packages.adb` 的签名（本次构建的密钥）和每个包的哈希。

## pa220-pkgrestore

```
pa220-pkgrestore status    # 记录了哪些、待重装、失败
pa220-pkgrestore retry     # 失败的再试一次
pa220-pkgrestore clear     # 清除待重装和失败的记录
```

用 apk 装或删的包（只记明确装的，不记依赖）记录在 `/etc/pa220/packages.user`，升级时随配置保留，升级后第一次启动等到软件源能连上就自动重做。

## pa220-tz

```
pa220-tz status      # 状态
pa220-tz auto        # 查询一次并设置
pa220-tz enable      # 打开自动（也会覆盖手动选的时区），并查询一次
pa220-tz disable     # 关闭自动
```

查询会向公共的 IP 地理位置服务发请求（对方能看到公网 IP）。只接受 LuCI 认识的时区，否则什么也不改。

## pa220-octeon

```
pa220-octeon         # 片上单元报告
pa220-octeon --tsv
```

## 其他

- `/sys/module/pa220/parameters/qsgmii`：QSGMII lane lock 状态；`echo 1 >` 重新检查并复位，`echo 0 >` 只检查。
- `/sys/module/pa220/parameters/link_irq_state`：网口中断状态和计数。
- `ethtool -S ethN`：网口统计（FCS 错误、丢包等）。

# 构建

## 组成

| 路径 | 内容 |
|---|---|
| `openwrt/` | OpenWrt 覆盖层：`build.sh` 组装，`files/` 新增或替换的文件，`patches/` 补丁，`luci-patches/` LuCI 补丁，`i18n/` 中文，`ci/` 内核模块源脚本。说明见 [openwrt/README.md](../openwrt/README.md) |
| `scripts/pa220-install-p3` | 旧 RAM 镜像用的安装脚本，组装时放进镜像 |
| `scripts/pa220-openwrt-verify.sh` | 成品核对脚本 |
| `tests/host/` | 主机测试（busybox sh / node），CI 每次推送都跑 |
| `u-boot/` | U-Boot 二进制和 sha256 |
| `records/builds/`、`records/verify/` | CI 写入的构建记录和核对报告 |

上游：原作者的移植 [sdzbzyh/pa220-openwrt@801717ba](https://github.com/sdzbzyh/pa220-openwrt/tree/801717ba)（fork 自 IronDemiGod/pa220-openwrt），OpenWrt v25.12.6。`build.sh` 按固定提交拉取。

## CI（`.github/workflows/pa220-openwrt.yml`）

| job | 什么时候 | 做什么 |
|---|---|---|
| `check` | 每次推送改到 `openwrt/`、相关测试或工作流 | 主机测试；组装 + OpenWrt `setup.sh`（clone、feeds、defconfig）；核对配置项和关键文件。不编译固件 |
| `build` | `openwrt/BUILD-REQUEST` 有改动的推送，或手动运行 | 完整编译（约 2 小时）；镜像发布到 pre-release `pa220-openwrt-rN`；内核模块源发布到 `pa220-openwrt-rN-kmods-a/b/c/d`；离线模块包；构建记录提交到 `records/builds/rN.txt` |
| `verify` | `build` 成功后 | 下载刚发布的镜像，按构建提交逐项核对（内核补丁字符串、覆盖层文件逐字节一致、模块源可下载等），报告提交到 `records/verify/rN.txt` |

**发布编号** rN = 运行编号 + 24。r3–r24 是在原来的开发仓库里构建的，本仓库从 r25 起。只跑了 `check` 的推送也会占用一个运行编号，所以 rN 不一定连续。

要发起一次构建：改 `openwrt/BUILD-REQUEST`（写上这次构建的原因和改动），和代码一起推送。

已有的 release 想再核对一次：Actions → “PA-220 OpenWrt release verify (manual)” → 填 tag。

U-Boot：`u-boot/` 有改动时，`.github/workflows/u-boot-release.yml` 按 `u-boot/VERSION` 发布 `pa220-u-boot-<版本>`（同版本已存在就不动）。

## 本地构建

需要 Linux 和 OpenWrt 的编译依赖（见 CI 的 “Build dependencies” 一步），约 100 GB 磁盘。

```
sh openwrt/build.sh /path/to/work
cd /path/to/work/openwrt
make download -j8
make -j$(nproc) IGNORE_ERRORS=m
```

镜像在 `bin/targets/octeon/generic/`。本地构建的镜像没有内核模块源地址（`PA220_KMODS_URL_BASE` 只在 CI 里设置）。

## 主机测试

```
sudo apt-get install busybox
bash tests/host/pa220-openwrt-lib/run.sh
bash tests/host/pa220-openwrt-lib/boot.sh
bash tests/host/pa220-openwrt-lib/install.sh
for t in sensors feeds pkgrestore usb-mount tz octeon flow-offload check thermal; do sh tests/host/pa220-$t/run.sh; done
node tests/host/pa220-luci/feeds-view.js
node tests/host/pa220-luci/tz-view.js
```

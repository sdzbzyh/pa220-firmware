# CI 记录

- `builds/rN.txt`：构建 job 写入。第一行是运行编号和构建提交，然后是 release 名、镜像的 sha256、内核模块源（每个源的包数、`kmods-d` 取包测试）、没有编译成功的模块包、OpenWrt 版本。
- `verify/rN.txt`：verify job 写入。按构建提交核对成品镜像的完整报告，最后一行是通过/失败数。

r24 及以前的记录在原来的开发仓库里。r24 的 sha256（`pa220-openwrt-r24`，构建提交 `385e4701`，核对 152/0）：

```
c891465e556155a377cd7de7bf6f68e2e05fc4c2392a6281e16e232caedb2fbe  openwrt-octeon-generic-pan_pa-220-targz-sysupgrade.tar
1f425dfb12b4ba0b30928e13f256adf1b37006efcc93d3867abf3fee526e5473  openwrt-octeon-generic-pan_pa-220-initramfs-kernel.bin
```

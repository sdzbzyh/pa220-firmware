PA-220 U-Boot v34d (U-Boot 2013.07, Cavium OCTEON SDK, with a web UI).

- `u-boot-octeon_pa220.bin`: 1,605,288 bytes, crc32 `9bb69527`, banner `U-Boot 2013.07 (Build time: Dec 06 2026 - 07:51:07)`
- Goes to SPI 0x250000 (window 0x200000). The stock boot stages and the stock U-Boot stay untouched.
- Tested on a PA-220 (boot, web UI, U-Boot update, initramfs boot, boot manager, one-time boot `pa220_once`).

Installation: docs/INSTALL.md. 说明：docs/UBOOT.md。

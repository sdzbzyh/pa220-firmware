#!/bin/sh
#
# Host tests for /usr/sbin/pa220-boot (busybox sh): fake rootfs with a
# file-backed fw_printenv/fw_setenv, a minimal jshn, a fake SPI (the real
# published U-Boot binary at 0x250000; v34c simulated from it) and a fake factory eMMC.
#
#   bash tests/host/pa220-openwrt-lib/boot.sh
#
[ -z "$PA220_TEST_INNER" ] && exec env PA220_TEST_INNER=1 busybox sh "$0" "$@"

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
BF=$ROOT/openwrt/files/target/linux/octeon/base-files
BOOT=$BF/usr/sbin/pa220-boot
UBOOT_BIN=$ROOT/u-boot/u-boot-octeon_pa220.bin
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
R=$T/root
. "$HERE/common.sh"

mkdir -p "$R/lib/functions" "$R/usr/share/libubox" "$R/etc" "$R/dev" "$R/tmp" "$R/boot"
cp "$BF/lib/functions/pa220.sh" "$R/lib/functions/pa220.sh"
echo 'find_mtd_index() { [ "$1" = spi-flash ] && echo 0; }' > "$R/lib/functions.sh"
echo '/dev/mtd1 0x0 0x2000 0x10000' > "$R/etc/fw_env.config"

# minimal jshn: objects and arrays (unnamed members inside arrays)
cat > "$R/usr/share/libubox/jshn.sh" <<'EOF'
_j= _sep=
_jesc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
_jk() { [ -n "$1" ] && printf '"%s":' "$1"; }
_jadd() { _j="$_j$_sep$1"; _sep=,; }
json_init() { _j='{'; _sep=; }
json_add_string() { _jadd "$(_jk "$1")\"$(_jesc "$2")\""; }
json_add_int() { _jadd "$(_jk "$1")$2"; }
json_add_boolean() { if [ "$2" = 1 ]; then _jadd "$(_jk "$1")true"; else _jadd "$(_jk "$1")false"; fi; }
json_add_object() { _jadd "$(_jk "$1"){"; _sep=; }
json_close_object() { _j="$_j}"; _sep=,; }
json_add_array() { _jadd "$(_jk "$1")["; _sep=; }
json_close_array() { _j="$_j]"; _sep=,; }
json_dump() { echo "$_j}"; }
EOF

# fw_printenv / fw_setenv on a name=value file
cat > "$T/bin/fw_printenv" <<'EOF'
#!/bin/sh
E=$PA220_ROOTFS/env
[ -f "$E.badcrc" ] && echo "Warning: Bad CRC, using default environment" >&2
if [ "$1" = -n ]; then
	grep "^$2=" "$E" | head -1 | cut -d= -f2-
	exit 0
fi
cat "$E"
EOF
cat > "$T/bin/fw_setenv" <<'EOF'
#!/bin/sh
E=$PA220_ROOTFS/env
echo "fw_setenv $*" >> "$PA220_ROOTFS/setenv.log"
n=$1; shift
grep -v "^$n=" "$E" > "$E.new"
[ $# -gt 0 ] && echo "$n=$*" >> "$E.new"
mv "$E.new" "$E"
EOF
chmod +x "$T/bin/"*
export PA220_ROOTFS="$R"

panos_disk "ext4 rootfs"; running 3
mkkernel "$R/boot/vmlinux.oct3-mp" "CMDLINE:-root=/dev/mmcblk0p3 rootwait"

mkspi() { # mkspi [extra string appended to the U-Boot image]
	{ head -c $((37 * 65536)) /dev/zero; cat "$UBOOT_BIN"; [ -n "$1" ] && printf '\000%s\000' "$1"; } > "$R/dev/mtd0"
	rm -f "$R/tmp/pa220-uboot.strings"
}
KCMD='ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp && bootoctlinux 0x21000000 numcores=4 endbootargs'
printf 'bootdelay=3\nbootcmd=%s\n' "$KCMD" > "$R/env"
pb() { busybox sh "$BOOT" "$@"; }
envget() { grep "^$1=" "$R/env" | cut -d= -f2-; }
js() { # js <json> <python expr on d>
	python3 -c "import json,sys; d=json.loads(sys.argv[1]); print($2)" "$1"
}

if [ ! -f "$UBOOT_BIN" ]; then echo "SKIP: $UBOOT_BIN missing"; exit 0; fi
# The published BIN (v34d+) has pa220_once; a copy with that name blanked
# out stands for v34c (pa220boot, no one-time requests).
BANNER=$(strings -n 8 "$UBOOT_BIN" | grep -a -m1 '^U-Boot 2013.07 (Build time: ')
python3 - "$UBOOT_BIN" "$T/v34c.bin" <<'PY'
import sys
b = open(sys.argv[1], 'rb').read()
assert b'pa220boot' in b
open(sys.argv[2], 'wb').write(b.replace(b'pa220_once', b'pa220_xxxx'))
PY
UBOOT_REAL=$UBOOT_BIN UBOOT_BIN=$T/v34c.bin
mkspi

# ---- status ----
st=$(pb status)
eq "status layout" "$(js "$st" "d['layout']")" inroot
eq "status running" "$(js "$st" "d['running']")" 3
eq "status root" "$(js "$st" "d['root']")" 3
eq "status PAN-OS table" "$(js "$st" "d['panos_table']")" True
eq "status parts" "$(js "$st" "' '.join('%d:%s:%s' % (p['index'], p['type'], p.get('label', '')) for p in d['parts'])")" \
	"1:ext2:maint 2:ext3:sysroot0 3:ext4:rootfs 4:extended: 5:ext3:pancfg 6:ext3:panrepo 7:other: 8:ext3:panlogs"
eq "status parts sectors" "$(js "$st" "d['parts'][2]['start'], d['parts'][2]['sectors']")" "8004032 8000064"
eq "status uboot banner" "$(js "$st" "d['uboot']")" "$BANNER"
eq "status has_pa220boot (v34c)" "$(js "$st" "d['has_pa220boot']")" True
eq "status has_once (v34c: no)" "$(js "$st" "d['has_once']")" False
eq "status env" "$(js "$st" "d['env']")" True
eq "status mode kernel" "$(js "$st" "d['mode']")" kernel
eq "status kernel root" "$(js "$st" "d['kernel']['root']")" 3
eq "status backup missing" "$(js "$st" "d['backup']['present']")" False

# ---- default ----
pb default pa220boot >/dev/null
eq "default pa220boot" "$(envget bootcmd)" "pa220boot mmc 0:3"
eq "status mode pa220boot" "$(js "$(pb status)" "d['mode']")" pa220boot
pb default kernel >/dev/null
eq "default kernel" "$(envget bootcmd)" "ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp || ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp.bak; bootoctlinux 0x21000000 numcores=4 endbootargs"
eq "status mode kernel (generated form)" "$(js "$(pb status)" "d['mode']")" kernel
pb default nonsense >/dev/null 2>&1
eq "default nonsense refused" "$?" 1

# ---- once needs pa220_once in U-Boot ----
pb once web >/dev/null 2>&1; rc=$?
eq "once web refused on v34c" "$rc" 1
eq "... env untouched" "$(envget pa220_once)" ""
UBOOT_BIN=$UBOOT_REAL; mkspi
eq "status has_once (v34d)" "$(js "$(pb status)" "d['has_once']")" True
pb once web >/dev/null
eq "once web" "$(envget pa220_once)" web
eq "status once" "$(js "$(pb status)" "d['once']")" web
pb once-clear >/dev/null
eq "once-clear" "$(grep -c '^pa220_once=' "$R/env")" 0
pb once bak >/dev/null 2>&1
eq "once bak without .bak refused" "$?" 1
cp "$R/boot/vmlinux.oct3-mp" "$R/boot/vmlinux.oct3-mp.bak"
pb once bak >/dev/null
eq "once bak -> bak3" "$(envget pa220_once)" bak3
pb once reboot >/dev/null 2>&1
eq "once <other> refused" "$?" 1
eq "... pending value kept" "$(envget pa220_once)" bak3
pb once-clear >/dev/null

# ---- safety ----
touch "$R/env.badcrc"
: > "$R/setenv.log"
pb default pa220boot >/dev/null 2>&1
eq "bad CRC: default refused" "$?" 1
eq "bad CRC: status env false" "$(js "$(pb status)" "d['env']")" False
eq "bad CRC: fw_setenv never called" "$(wc -c < "$R/setenv.log")" 0
rm "$R/env.badcrc"
mv "$R/etc/fw_env.config" "$R/etc/fw_env.config.off"
pb default pa220boot >/dev/null 2>&1
eq "no fw_env.config: refused" "$?" 1
mv "$R/etc/fw_env.config.off" "$R/etc/fw_env.config"
printf 'bootdelay=3\nbootcmd=%s\n' "$KCMD" > "$R/env"
split_disk; running 2
pb default pa220boot >/dev/null 2>&1
eq "split layout: refused" "$?" 1
eq "bootcmd unchanged after refusals" "$(envget bootcmd)" "$KCMD"
eq "split layout: status still works" "$(js "$(pb status)" "d['layout']")" split

# ---- OpenWrt somewhere else: everything follows the running partition ----
whole_disk; running 1
mkkernel "$R/boot/vmlinux.oct3-mp" "CMDLINE:-root=/dev/mmcblk0p1 rootwait"
st=$(pb status)
eq "whole disk: root 1" "$(js "$st" "d['root']")" 1
eq "whole disk: mode custom (bootcmd still names p3)" "$(js "$st" "d['mode']")" custom
eq "whole disk: no PAN-OS table" "$(js "$st" "d['panos_table']")" False
pb default pa220boot >/dev/null
eq "whole disk: default pa220boot -> p1" "$(envget bootcmd)" "pa220boot mmc 0:1"
pb default kernel >/dev/null
eq "whole disk: default kernel -> p1" "$(envget bootcmd)" "ext4load mmc 0:1 0x21000000 /boot/vmlinux.oct3-mp || ext4load mmc 0:1 0x21000000 /boot/vmlinux.oct3-mp.bak; bootoctlinux 0x21000000 numcores=4 endbootargs"
eq "whole disk: mode kernel" "$(js "$(pb status)" "d['mode']")" kernel
pb once bak >/dev/null
eq "whole disk: once bak -> bak1" "$(envget pa220_once)" bak1

echo
echo "pa220-boot: $pass passed, $fail failed"
[ $fail = 0 ]

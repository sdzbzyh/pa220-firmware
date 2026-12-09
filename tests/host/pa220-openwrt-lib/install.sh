#!/bin/sh
#
# Host tests for /usr/sbin/pa220-install (busybox sh): the installer picks
# its target from what is on the (fake) eMMC. See common.sh.
#
#   bash tests/host/pa220-openwrt-lib/install.sh
#
[ -z "$PA220_TEST_INNER" ] && exec env PA220_TEST_INNER=1 busybox sh "$0" "$@"

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
BF=$ROOT/openwrt/files/target/linux/octeon/base-files
INST=$BF/usr/sbin/pa220-install
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
. "$HERE/common.sh"
R=$T/root
mkdir -p "$R/lib/functions" "$R/etc"
cp "$BF/lib/functions/pa220.sh" "$R/lib/functions/pa220.sh"
echo 'board_name() { echo pan,pa-220; }' > "$R/lib/functions.sh"
echo '/dev/mtd1 0x0 0x2000 0x10000' > "$R/etc/fw_env.config"
cat > "$T/bin/fw_printenv" <<'EOF'
#!/bin/sh
E=$PA220_ROOTFS/env
[ -f "$E" ] || { echo "Warning: Bad CRC, using default environment" >&2; exit 0; }
if [ "$1" = -n ]; then grep "^$2=" "$E" | head -1 | cut -d= -f2-; exit 0; fi
cat "$E"
EOF
cat > "$T/bin/fw_setenv" <<'EOF'
#!/bin/sh
E=$PA220_ROOTFS/env
n=$1; shift
grep -v "^$n=" "$E" > "$E.new"; [ $# -gt 0 ] && echo "$n=$*" >> "$E.new"; mv "$E.new" "$E"
EOF
chmod +x "$T/bin/"*
export PA220_ROOTFS="$R" PA220_FW_ENV_CONFIG="$R/etc/fw_env.config" FAKE_DISK_SECTORS=61071360
IMG=$T/up.tar
mkimage "$IMG" "CMDLINE:-root=/dev/mmcblk0p3 rootfstype=ext4 rootwait"
inst() { # inst <stdin-answer> <args...>: output in $T/out, rc returned
	local a=$1; shift
	echo "$a" | busybox sh "$INST" "$@" > "$T/out" 2>&1
}
has() { grep -q -F -- "$1" "$T/out"; }
env_bootcmd() { grep '^bootcmd=' "$R/env" | cut -d= -f2-; }
running ram

# ---- PAN-OS table, OpenWrt already in p3: reinstalled in place ----
panos_disk "ext4 rootfs"; openwrt_in 3
printf 'bootcmd=pa220boot mmc 0:3\nbootdelay=2\n' > "$R/env"
: > "$STUB_LOG"
inst yes "$IMG"; rc=$?
eq "PAN-OS/p3: rc" "$rc" 0
check "... reason: existing OpenWrt" has "Plan (existing OpenWrt root)"
check "... scan lists PAN-OS" has 'ext3 "sysroot0"'
eq "... new root in p3" "$(cat "$T/diskp3.d/etc/release")" new
eq "... kernel root p3" "$(busybox strings "$T/diskp3.d/boot/vmlinux.oct3-mp" | grep -o 'mmcblk0p[0-9]')" mmcblk0p3
eq "... .bak = copy of the new kernel" "$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp.bak")" "$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp")"
eq "... only p3 formatted" "$(grep mkfs "$STUB_LOG" | grep -c "diskp3$") $(grep -c mkfs "$STUB_LOG")" "1 1"
check "... PAN-OS untouched" untouched 1 2 5 6 7 8
eq "... bootcmd set" "$(env_bootcmd)" "ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp || ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp.bak; bootoctlinux 0x21000000 numcores=4 endbootargs"
check "... probe mount was ro,noload" grep -q "mount-opts ro,noload" "$STUB_LOG"

# ---- PAN-OS only (p3 = sysroot1): nothing chosen, suggestion ----
panos_disk "ext3 sysroot1"; echo "pan-os p3" > "$T/diskp3.d/keep"
: > "$STUB_LOG"
inst yes "$IMG"; rc=$?
eq "PAN-OS only: refused" "$rc" 1
check "... suggests --part 3" has "pa220-install --part 3"
eq "... nothing formatted" "$(grep -c mkfs "$STUB_LOG")" 0
inst "yes" --part 3 "$IMG"; rc=$?
eq "--part 3 on sysroot1 with 'yes': cancelled" "$rc" 1
check "... asks for ERASE p3" has "Type ERASE p3"
check "... empty slot: generic prompt" has "is not empty and not OpenWrt"
check "... warns PAN-OS keeps one slot" has "PAN-OS keeps one system slot: p2 \"sysroot0\""
check "... warns against PAN-OS upgrade/reset" has "do not upgrade or reset PAN-OS"
check "... p3 untouched" untouched 3
inst "ERASE p3" --part 3 --no-bootcmd "$IMG"; rc=$?
eq "--part 3 + ERASE p3: installed" "$rc" 0
eq "... kernel root p3" "$(busybox strings "$T/diskp3.d/boot/vmlinux.oct3-mp" | grep -o 'mmcblk0p[0-9]')" mmcblk0p3
check "... others untouched" untouched 1 2 5 6 7 8
check "... --no-bootcmd: prints the command" has "setenv bootcmd 'ext4load mmc 0:3"

# ---- p3 = sysroot1 holding an installed PAN-OS ----
panos_disk "ext3 sysroot1"; mkdir -p "$T/diskp3.d/boot"
ln -s vmlinux-3.10.87-oct3-mp "$T/diskp3.d/boot/vmlinux.oct3-mp"
echo "pan-os p3" > "$T/diskp3.d/keep"
: > "$STUB_LOG"
inst "yes" --part 3 "$IMG"; rc=$?
eq "installed PAN-OS on p3, 'yes': cancelled" "$rc" 1
check "... plan names the installed PAN-OS" has "WITH AN INSTALLED PAN-OS: it is erased"
check "... prompt names the installed PAN-OS" has "holds an installed PAN-OS"
check "... table marks the slot" has "PAN-OS system slot"
check "... looked at read-only" grep -q "mount-opts ro,noload" "$STUB_LOG"
eq "... nothing formatted" "$(grep -c mkfs "$STUB_LOG")" 0
check "... p3 untouched" untouched 3

# ---- refusals ----
inst yes --part 4 "$IMG"; eq "--part 4 (extended) refused" "$?" 1
inst yes --part 7 "$IMG"; eq "--part 7 (< 256 MiB) refused" "$?" 1
inst yes --part 9 "$IMG"; eq "--part 9 (missing) refused" "$?" 1
panos_disk "ext4 rootfs"; openwrt_in 3; openwrt_in 6
inst yes "$IMG"; rc=$?
eq "OpenWrt in two partitions: refused" "$rc" 1
check "... asks for --part" has "choose one with --part N"
echo "/dev/mmcblk0p2 /mnt ext3 ro 0 0" >> "$T/mounts"
sed -i "s|/dev/mmcblk0p2|$T/diskp2|" "$T/mounts"
inst yes --part 3 "$IMG"; eq "a mounted partition: refused" "$?" 1
running ram
running 3
inst yes "$IMG"; eq "not from the RAM image: refused" "$?" 1
running ram

# ---- the only empty partition is picked ----
cleardisk
mkpart 1 2048 1000000 ext3 something; echo "keep p1" > "$T/diskp1.d/keep"
mkpart 2 1002048 2000000 empty
mkpart 3 3002048 1000 empty
: > "$STUB_LOG"
inst yes --plan; rc=$?
eq "--plan: rc 0" "$rc" 0
check "... picks the empty p2" has "Plan (the only empty partition)"
eq "... --plan writes nothing" "$(grep -c -e mkfs -e sfdisk "$STUB_LOG")" 0
printf 'bootcmd=x\n' > "$R/env"
inst yes "$IMG"; rc=$?
eq "empty p2: installed" "$rc" 0
eq "... kernel root p2" "$(busybox strings "$T/diskp2.d/boot/vmlinux.oct3-mp" | grep -o 'mmcblk0p[0-9]')" mmcblk0p2
check "... p1 untouched" untouched 1
check "... bootcmd p2" sh -c "grep -q '^bootcmd=ext4load mmc 0:2 ' '$R/env'"
rm -f "$R/env"
cleardisk; mkpart 1 2048 1000000 empty; mkpart 2 1002048 2000000 empty
inst yes "$IMG"; eq "two empty partitions: refused" "$?" 1

# ---- bad CRC: bootcmd left alone ----
cleardisk; mkpart 1 2048 2000000 empty
inst yes "$IMG"; rc=$?
eq "env unreadable: still installs" "$rc" 0
check "... and says so" has "not readable from here"
check "... no env file created" [ ! -f "$R/env" ]

# ---- whole disk ----
panos_disk "ext4 rootfs"; openwrt_in 3
printf 'bootcmd=pa220boot mmc 0:3\n' > "$R/env"
: > "$STUB_LOG"
inst yes --whole-disk "$IMG"; rc=$?
eq "--whole-disk with 'yes': cancelled" "$rc" 1
eq "... nothing written" "$(grep -c -e mkfs -e sfdisk "$STUB_LOG")" 0
check "... PAN-OS untouched" untouched 1 2 5 6 7 8
inst WIPE --whole-disk --root-size 1024 "$IMG"; rc=$?
eq "--whole-disk + WIPE" "$rc" 0
eq "... new table p1 size" "$(cat "$T/sys/mmcblk0p1/size")" $((1024 * 2048))
eq "... p2 = rest" "$(cat "$T/sys/mmcblk0p2/start") $(cat "$T/sys/mmcblk0p2/size")" "2099200 $((61071360 - 2099200))"
eq "... p2 label data" "$(busybox sh -c ". '$R/lib/functions/pa220.sh'; pa220_probe '$T/diskp2'")" "ext4 data"
eq "... kernel root p1" "$(busybox strings "$T/diskp1.d/boot/vmlinux.oct3-mp" | grep -o 'mmcblk0p[0-9]')" mmcblk0p1
check "... data mount uci-default" grep -q "fstab.pa220data.label=data" "$T/diskp1.d/etc/uci-defaults/90-pa220-data"
check "... bootcmd p1" sh -c "grep -q '^bootcmd=ext4load mmc 0:1 ' '$R/env'"
inst yes --whole-disk --root-size 100 "$IMG"; eq "--root-size 100 refused" "$?" 1
inst yes --whole-disk --part 1 "$IMG"; eq "--whole-disk with --part refused" "$?" 1

echo
echo "pa220-install: $pass passed, $fail failed"
[ $fail = 0 ]

#!/bin/sh
#
# Host tests for openwrt/files/.../lib/functions/pa220.sh (busybox sh):
# disk scan, layout detection on different partition tables, kernel
# command line, image check, sysupgrade. Fake disks, see common.sh.
#
#   bash tests/host/pa220-openwrt-lib/run.sh   (re-execs under busybox sh)
#
[ -z "$PA220_TEST_INNER" ] && exec env PA220_TEST_INNER=1 busybox sh "$0" "$@"

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
LIB=$ROOT/openwrt/files/target/linux/octeon/base-files/lib/functions/pa220.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
. "$HERE/common.sh"
. "$LIB"
# a subshell that sources the library afresh (for "must fail" checks)
fails() { ! (. "$LIB"; "$@") >/dev/null 2>&1; }

# ---- probe ----
for t in elf ext2 ext3 ext4 vfat other empty; do
	mksb "$T/p" "$t" lbl
	case $t in ext*) want="$t lbl" ;; *) want="$t -" ;; esac
	eq "probe $t" "$(pa220_probe "$T/p")" "$want"
done
mksb "$T/p" ext4 'a b'
eq "probe label with a space" "$(pa220_probe "$T/p")" "ext4 a_b"
head -c 100 /dev/zero > "$T/p"
eq "probe short device" "$(pa220_probe "$T/p")" "unreadable -"
eq "probe missing device" "$(pa220_probe "$T/nothere")" "unreadable -"

# ---- scan ----
panos_disk "ext4 rootfs"
eq "scan PAN-OS table" "$(pa220_scan | tr '\n' '|')" \
"1 16 3952 ext2 maint|2 3968 8000064 ext3 sysroot0|3 8004032 8000064 ext4 rootfs|4 16004096 2 extended -|5 16004112 24000048 ext3 pancfg|6 40004176 8000048 ext3 panrepo|7 48004240 3952 other -|8 48008208 9794544 ext3 panlogs|"
check "PAN-OS table recognised" pa220_panos_table

# ---- layout: wherever OpenWrt is ----
running 3
eq "PAN-OS + OpenWrt p3, running p3: inroot" "$(pa220_layout)" inroot
eq "... root p3" "$(pa220_root_part)" 3
eq "... rootdev" "$(pa220_rootdev)" "$T/diskp3"
running ram
eq "... from the RAM image: root found by label" "$(pa220_root_part)" 3
panos_disk "ext3 sysroot1"
eq "PAN-OS only, RAM: unknown" "$(pa220_layout)" unknown
check "... returns 1" fails pa220_layout
panos_disk "ext4 rootfs"
mksb "$T/diskp6" ext4 rootfs
check "two rootfs partitions, RAM: ambiguous -> refused" fails pa220_root_part
running 3
eq "two rootfs partitions, running p3: the running one" "$(pa220_root_part)" 3
whole_disk; running 1
eq "whole disk, running p1: inroot" "$(pa220_layout)" inroot
eq "... root p1" "$(pa220_root_part)" 1
check "... not the PAN-OS table" fails pa220_panos_table
split_disk; running 2
eq "split layout" "$(pa220_layout)" split
eq "... boot partition" "$(pa220_boot_part 2)" 1
running ram
check "split, from RAM: boot partition without our kernel -> not split" [ "$(pa220_layout)" != split ]
mkkernel "$T/diskp1.d/vmlinux.oct3-mp" "CMDLINE:-root=/dev/mmcblk0p2 X"
eq "split, from RAM: boot partition holds our kernel -> split" "$(pa220_layout)" split
running 2
mkdir -p "$T/diskp2.d/boot"
mkkernel "$T/diskp2.d/boot/vmlinux.oct3-mp" "CMDLINE:-root=/dev/mmcblk0p2 X"
echo "/dev/mmcblk0p1 /boot ext3 rw 0 0" >> "$T/mounts"
eq "split, running, /boot mounted: still split" "$(pa220_layout)" split
# a foreign ext partition labelled "boot" next to our inroot OpenWrt
panos_disk "ext4 rootfs"; openwrt_in 3; mksb "$T/diskp7" ext2 boot
running 3; : > "$STUB_LOG"
eq "foreign 'boot' (p7), running p3 with its kernel: inroot" "$(pa220_layout)" inroot
check "... p7 not even mounted" fails grep -q diskp7 "$STUB_LOG"
running ram; : > "$STUB_LOG"
eq "foreign 'boot' (p7), from RAM: inroot (no kernel in p7)" "$(pa220_layout)" inroot
check "... p7 looked at read-only only" [ "$(grep -B1 "mount $T/diskp7 " "$STUB_LOG" | grep -c 'mount-opts ro,noload')" = "$(grep -c "mount $T/diskp7 " "$STUB_LOG")" ]
mkimage "$T/img.tar" "CMDLINE:-root=/dev/mmcblk0p3 NEW"; : > "$STUB_LOG"
check "foreign 'boot': sysupgrade from RAM goes inroot" pa220_do_upgrade "$T/img.tar"
eq "... kernel written into p3" "$(pa220_kernel_root "$T/diskp3.d/boot/vmlinux.oct3-mp" | cut -d' ' -f2)" 3
check "... p7 untouched" untouched 7
check "... only p3 formatted" [ "$(grep -c mkfs "$STUB_LOG")" = 1 ] && grep mkfs "$STUB_LOG" | grep -q "diskp3$"
check "... p7 never mounted writable" [ "$(grep -B1 "mount $T/diskp7 " "$STUB_LOG" | grep -c 'mount-opts ro,noload')" = "$(grep -c "mount $T/diskp7 " "$STUB_LOG")" ]
split_disk; running 7
check "running from a partition that does not exist -> refused" fails pa220_root_part

# ---- running root ----
echo "rootfs / rootfs rw 0 0" > "$T/mounts"
echo "/dev/root / ext4 rw 0 0" >> "$T/mounts"
echo "-root=/dev/mmcblk0p3 rootfstype=ext4 rootwait console=ttyS0,115200" > "$T/cmdline"
eq "running root p3 (last / entry wins)" "$(pa220_running_root)" 3
echo "console=ttyS0" > "$T/cmdline"
check "no root= -> failure" fails pa220_running_root
echo "root=/dev/mmcblk0p12 x" > "$T/cmdline"
check "p12 -> failure" fails pa220_running_root

# ---- bootcmd ----
eq "bootcmd p3" "$(pa220_bootcmd 3)" \
	"ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp || ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp.bak; bootoctlinux 0x21000000 numcores=4 endbootargs"
eq "kind: generated" "$(pa220_bootcmd_kind "$(pa220_bootcmd 1)" 1)" kernel
eq "kind: v34 install-p3 form" "$(pa220_bootcmd_kind "ext4load mmc 0:3 0x21000000 /boot/vmlinux.oct3-mp && bootoctlinux 0x21000000 numcores=4 endbootargs" 3)" kernel
eq "kind: other partition is custom" "$(pa220_bootcmd_kind "$(pa220_bootcmd 3)" 1)" custom
eq "kind: pa220boot" "$(pa220_bootcmd_kind "pa220boot mmc 0:1" 1)" pa220boot
eq "kind: empty" "$(pa220_bootcmd_kind "" 1)" none

# ---- kernel command line ----
K=$T/k.elf
mkkernel "$K" "CMDLINE:-root=/dev/mmcblk0p2 rootfstype=ext4 rootwait console=ttyS0,115200"
eq "cmdline offset/digit" "$(pa220_kernel_root "$K")" "$((8 + 3000 + 27)) 2"
pa220_kernel_set_root "$K" 3 >/dev/null
eq "set_root 3" "$(pa220_kernel_root "$K")" "$((8 + 3000 + 27)) 3"
eq "set_root keeps size" "$(wc -c < "$K")" "$((8 + 3000 + 74 + 500 + 8))"
check "set_root 3 again is a no-op" pa220_kernel_set_root "$K" 3
pa220_kernel_set_root "$K" 9 >/dev/null
eq "set_root 9" "$(pa220_kernel_root "$K" | cut -d' ' -f2)" 9
check "set_root rejects 0" fails pa220_kernel_set_root "$K" 0
mkkernel "$K" "xyzzyCMDLINE:-root=/dev/mmcblk0p2 rootwait"
eq "printable bytes before the needle" "$(pa220_kernel_root "$K")" "$((8 + 3000 + 5 + 27)) 2"
mkkernel "$K" "CMDLINE:-root=/dev/mmcblk0p2 x CMDLINE:-root=/dev/mmcblk0p2 y"
check "two needles -> refused" fails pa220_kernel_root "$K"
mkkernel "$K" "CMDLINE:root=/dev/mmcblk0p2 rootwait"
check "no leading '-' -> refused" fails pa220_kernel_root "$K"
mkkernel "$K" "CMDLINE:-root=/dev/mmcblk0p23 rootwait"
check "p23 -> refused" fails pa220_kernel_root "$K"

# ---- image check ----
IMG=$T/up.tar
mkimage "$IMG" "CMDLINE:-root=/dev/mmcblk0p3 rootfstype=ext4 rootwait"
panos_disk "ext4 rootfs"; running 3
check "check_image PAN-OS table, running p3" pa220_check_image "$IMG"
case "$(pa220_check_image "$IMG")" in *"inroot layout, OpenWrt root p3"*) ok "check_image names the target" ;; *) bad "check_image message" ;; esac
running ram
check "check_image from the RAM image" pa220_check_image "$IMG"
panos_disk "ext3 sysroot1"
check "check_image without an OpenWrt root refused" fails pa220_check_image "$IMG"
panos_disk "ext4 rootfs"; running 3
mkimage "$T/sq.tar" "CMDLINE:-root=/dev/mmcblk0p3 rootwait" squashfs
check "squashfs image refused" fails pa220_check_image "$T/sq.tar"
mkimage "$T/nocl.tar" "no command line here"
check "kernel without command line refused" fails pa220_check_image "$T/nocl.tar"
eq "check_image leaves no temp kernel" "$(ls "$T/tmp")" ""

# ---- sysupgrade, PAN-OS table, OpenWrt in p3 ----
panos_disk "ext4 rootfs"; openwrt_in 3; running 3
oldsha=$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp")
mkimage "$IMG" "CMDLINE:-root=/dev/mmcblk0p2 rootfstype=ext4 rootwait"
: > "$STUB_LOG"
check "do_upgrade PAN-OS/p3" pa220_do_upgrade "$IMG"
eq "new root unpacked" "$(cat "$T/diskp3.d/etc/release")" new
eq "new kernel points at p3" "$(pa220_kernel_root "$T/diskp3.d/boot/vmlinux.oct3-mp" | cut -d' ' -f2)" 3
eq ".bak = copy of the new kernel" "$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp.bak")" "$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp")"
check ".bak is not the old kernel (r12 panic: old kernel + new modules)" [ "$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp.bak")" != "$oldsha" ]
check "mkfs without 64bit/metadata_csum/orphan_file, label rootfs" \
	grep -q -- "-L rootfs -O ^64bit,^metadata_csum,^orphan_file $T/diskp3$" "$STUB_LOG"
eq "only p3 formatted" "$(grep -c mkfs "$STUB_LOG")" 1
check "PAN-OS partitions untouched" untouched 1 2 5 6 7 8
eq "p3 still found after the upgrade" "$(pa220_root_part)" 3
check "nothing left mounted" sh -c "! ls -l '$T/tmp' | grep -q -- '->'"

# ---- sysupgrade, whole-disk layout (OpenWrt in p1) ----
whole_disk; openwrt_in 1; running 1
: > "$STUB_LOG"
check "do_upgrade whole-disk/p1" pa220_do_upgrade "$IMG"
eq "kernel points at p1" "$(pa220_kernel_root "$T/diskp1.d/boot/vmlinux.oct3-mp" | cut -d' ' -f2)" 1
eq "only p1 formatted" "$(grep mkfs "$STUB_LOG" | grep -c "$T/diskp1$")" "$(grep -c mkfs "$STUB_LOG")"
check "data partition untouched" untouched 2

# ---- sysupgrade from the RAM image into an unformattable p3 ----
panos_disk "ext4 rootfs"; running ram
touch "$T/diskp3.d/.unformatted"
check "do_upgrade with p3 not mountable before" pa220_do_upgrade "$IMG"
eq ".bak written also without an old kernel" "$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp.bak")" "$(busybox sha256sum < "$T/diskp3.d/boot/vmlinux.oct3-mp")"

# kernel that can not be pointed at its partition: nothing formatted
panos_disk "ext4 rootfs"; openwrt_in 3; running 3
: > "$STUB_LOG"
check "do_upgrade refuses a kernel without command line" fails pa220_do_upgrade "$T/nocl.tar"
eq "... and formats nothing" "$(grep -c mkfs "$STUB_LOG")" 0

# ---- sysupgrade, split layout ----
split_disk; running 2
mkkernel "$T/diskp1.d/vmlinux.oct3-mp" "CMDLINE:-root=/dev/mmcblk0p2 OLD"
oldsha=$(busybox sha256sum < "$T/diskp1.d/vmlinux.oct3-mp")
mkimage "$IMG" "CMDLINE:-root=/dev/mmcblk0p3 rootfstype=ext4 rootwait"
: > "$STUB_LOG"
check "do_upgrade split" pa220_do_upgrade "$IMG"
eq "split: kernel points at p2" "$(pa220_kernel_root "$T/diskp1.d/vmlinux.oct3-mp" | cut -d' ' -f2)" 2
eq "split: .bak = copy of the new kernel" "$(busybox sha256sum < "$T/diskp1.d/vmlinux.oct3-mp.bak")" "$(busybox sha256sum < "$T/diskp1.d/vmlinux.oct3-mp")"
check "split: .bak is not the old kernel" [ "$(busybox sha256sum < "$T/diskp1.d/vmlinux.oct3-mp.bak")" != "$oldsha" ]
eq "split: root unpacked to p2" "$(cat "$T/diskp2.d/etc/release")" new
check "split: mkfs on p2 only" [ "$(grep mkfs "$STUB_LOG" | grep -c "$T/diskp2$")" = 1 ] 
eq "split: one mkfs" "$(grep -c mkfs "$STUB_LOG")" 1
# a "boot"-labelled partition without the kernel is not touched
split_disk; running 2
: > "$STUB_LOG"
check "split: boot partition without kernel -> refused" fails pa220_do_upgrade "$IMG"
eq "... nothing formatted" "$(grep -c mkfs "$STUB_LOG")" 0

echo
echo "pa220-openwrt-lib: $pass passed, $fail failed"
[ $fail = 0 ]

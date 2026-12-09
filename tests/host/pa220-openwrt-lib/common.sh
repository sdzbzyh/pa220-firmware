# Shared by run.sh, boot.sh and install.sh (sourced, busybox sh).
#
# Fake eMMC: partition N is
#   $T/sys/mmcblk0pN/{start,size}   sysfs
#   $T/diskpN                       first 4 KiB (superblock / ELF / zeros)
#   $T/diskpN.d/                    its files (what "mount" shows)
# Stubs in $T/bin: mount, umount, mkfs.ext4, sfdisk (+ busybox applet
# wrappers the host may lack). Every stub call is logged to $STUB_LOG.

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $*"; }
bad() { fail=$((fail + 1)); echo "FAIL $*"; }
check() { # check <desc> <cmd...>
	local d=$1; shift
	if "$@"; then ok "$d"; else bad "$d"; fi
}
eq() { # eq <desc> <got> <want>
	if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi
}

mkdir -p "$T/bin" "$T/sys" "$T/tmp"

# mksb <file> <elf|ext2|ext3|ext4|vfat|other|empty> [label]
cat > "$T/bin/mksb" <<'EOF'
#!/bin/sh
f=$1 t=$2 l=$3
w() { printf "$1" | dd of="$f" bs=1 seek="$2" conv=notrunc 2>/dev/null; }
head -c 4096 /dev/zero > "$f"
case "$t" in
elf) w '\177ELF' 0 ;;
ext2|ext3|ext4)
	w '\123\357' 1080
	[ "$t" = ext2 ] || w '\004' 1116
	[ "$t" = ext4 ] && w '\100\002' 1120
	[ -n "$l" ] && printf '%s' "$l" | dd of="$f" bs=1 seek=1144 conv=notrunc 2>/dev/null
	;;
vfat) w 'FAT32   ' 82; w '\125\252' 510 ;;
other) w 'junk' 0 ;;
empty) ;;
esac
exit 0
EOF
cat > "$T/bin/mount" <<'EOF'
#!/bin/sh
dev= dir=
while [ $# -gt 0 ]; do
	case "$1" in
	-t) shift ;;
	-o) echo "mount-opts $2" >> "$STUB_LOG"; shift ;;
	*) if [ -z "$dev" ]; then dev=$1; else dir=$1; fi ;;
	esac
	shift
done
[ -d "$dev.d" ] || exit 32
[ -f "$dev.d/.unformatted" ] && exit 32
rmdir "$dir" 2>/dev/null; rm -f "$dir"
ln -s "$dev.d" "$dir"
echo "mount $dev $dir" >> "$STUB_LOG"
EOF
cat > "$T/bin/umount" <<'EOF'
#!/bin/sh
[ -L "$1" ] || exit 1
rm -f "$1"
echo "umount $1" >> "$STUB_LOG"
EOF
cat > "$T/bin/mkfs.ext4" <<'EOF'
#!/bin/sh
dev= label= prev=
for a; do [ "$prev" = -L ] && label=$a; prev=$a; dev=$a; done
echo "mkfs.ext4 $*" >> "$STUB_LOG"
[ -e "$dev" ] || [ -d "$dev.d" ] || exit 1
rm -rf "$dev.d"; mkdir "$dev.d"
mksb "$dev" ext4 "$label"
EOF
# sfdisk (whole-disk): reads "start=S, size=Z" / "type=83" lines, makes a
# fresh fake table (first partition at 2048, the rest to $FAKE_DISK_SECTORS)
cat > "$T/bin/sfdisk" <<'EOF'
#!/bin/sh
echo "sfdisk $*" >> "$STUB_LOG"
D=${PA220_SYSBLOCK%/*}
rm -rf "$PA220_SYSBLOCK"/mmcblk0p* "${PA220_DISK}"p*
n=0 next=2048
while read -r line; do
	case "$line" in
	*type=*)
		n=$((n + 1))
		start=$next
		case "$line" in *start=*) start=${line#*start=}; start=${start%%,*} ;; esac
		case "$line" in *size=*) size=${line#*size=}; size=${size%%,*} ;; *) size=$((FAKE_DISK_SECTORS - start)) ;; esac
		mkdir -p "$PA220_SYSBLOCK/mmcblk0p$n"
		echo "$start" > "$PA220_SYSBLOCK/mmcblk0p$n/start"
		echo "$size" > "$PA220_SYSBLOCK/mmcblk0p$n/size"
		mksb "${PA220_DISK}p$n" empty
		mkdir -p "${PA220_DISK}p$n.d"
		next=$((start + size))
		;;
	esac
done
EOF
for a in hexdump strings sha256sum; do
	command -v "$a" >/dev/null 2>&1 ||
		printf '#!/bin/sh\nexec busybox %s "$@"\n' "$a" > "$T/bin/$a"
done
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" STUB_LOG="$T/stub.log"
export PA220_SYSBLOCK="$T/sys" PA220_CMDLINE_FILE="$T/cmdline" PA220_MOUNTS="$T/mounts" \
	PA220_DISK="$T/disk" PA220_BOOTMNT="$T/bootmnt" PA220_TMP="$T/tmp"
: > "$STUB_LOG"

# mkpart <n> <start> <size> [type [label]]
mkpart() {
	mkdir -p "$T/sys/mmcblk0p$1"
	echo "$2" > "$T/sys/mmcblk0p$1/start"
	echo "$3" > "$T/sys/mmcblk0p$1/size"
	if [ -n "$4" ]; then
		mksb "$T/diskp$1" "$4" "$5"
		mkdir -p "$T/diskp$1.d"
	fi
}
cleardisk() { rm -rf "$T/sys" "$T"/diskp*; mkdir -p "$T/sys"; }

# PAN-OS factory table as measured on the user's two eMMC backups
# (reports/pa220/LAB, REVIEW-1.md); p3 contents given as "<type> [label]"
panos_disk() {
	cleardisk
	mkpart 1 16 3952 ext2 maint
	mkpart 2 3968 8000064 ext3 sysroot0
	mkpart 3 8004032 8000064 $1
	mkpart 4 16004096 2
	mkpart 5 16004112 24000048 ext3 pancfg
	mkpart 6 40004176 8000048 ext3 panrepo
	mkpart 7 48004240 3952 other -	# swap
	mkpart 8 48008208 9794544 ext3 panlogs
	local n
	for n in 1 2 5 6 7 8; do echo "pan-os p$n" > "$T/diskp$n.d/keep"; done
}
# original pa220-install layout
split_disk() {
	cleardisk
	mkpart 1 2048 524288 ext3 boot
	mkpart 2 526336 57000000 ext4 rootfs
}
# whole-disk pa220-install layout
whole_disk() {
	cleardisk
	mkpart 1 2048 4194304 ext4 rootfs
	mkpart 2 4196352 53000000 ext4 data
	echo "data" > "$T/diskp2.d/keep"
}
running() { # running <N|ram>
	if [ "$1" = ram ]; then
		echo "rootfs / rootfs rw 0 0" > "$T/mounts"
	else
		echo "/dev/root / ext4 rw 0 0" > "$T/mounts"
		echo "-root=/dev/mmcblk0p$1 rootfstype=ext4 rootwait" > "$T/cmdline"
		# the live / of the running system is that partition's tree
		export PA220_LIVEROOT="$T/diskp$1.d"
	fi
}
untouched() { # untouched <N...>: diskpN.d/keep still says what it said
	local n
	for n; do
		[ -f "$T/diskp$n.d/keep" ] && grep -q -e "p$n" -e data "$T/diskp$n.d/keep" || return 1
	done
}

mkkernel() { # mkkernel <file> <cmdline-bytes>
	{ printf '\177ELF\002\002\001\000'; head -c 3000 /dev/zero | tr '\0' '\001'
	  printf '%s' "$2"; head -c 500 /dev/zero; printf 'trailer\000'; } > "$1"
}
mkimage() { # mkimage <tar> <kernel-cmdline> [squashfs]
	local d=$T/img/sysupgrade-pan_pa-220
	rm -rf "$T/img"; mkdir -p "$d" "$T/img/rootfs/etc" "$T/img/rootfs/lib/functions"
	mkkernel "$d/kernel" "$2"
	echo new > "$T/img/rootfs/etc/release"
	echo "DISTRIB_ID='OpenWrt'" > "$T/img/rootfs/etc/openwrt_release"
	echo lib > "$T/img/rootfs/lib/functions/pa220.sh"
	if [ "$3" = squashfs ]; then
		printf 'hsqs' > "$d/root"
	else
		(cd "$T/img/rootfs" && tar czf "$d/root" .)
	fi
	echo pan_pa-220 > "$d/CONTROL"
	(cd "$T/img" && tar cf "$1" sysupgrade-pan_pa-220)
}
# an installed OpenWrt in partition N (kernel at /boot)
openwrt_in() { # openwrt_in <N> [kernel-tag]
	mksb "$T/diskp$1" ext4 rootfs
	rm -rf "$T/diskp$1.d"; mkdir -p "$T/diskp$1.d/boot" "$T/diskp$1.d/etc"
	echo "DISTRIB_ID='OpenWrt'" > "$T/diskp$1.d/etc/openwrt_release"
	echo old > "$T/diskp$1.d/etc/release"
	mkkernel "$T/diskp$1.d/boot/vmlinux.oct3-mp" "CMDLINE:-root=/dev/mmcblk0p$1 ${2:-OLD}"
}

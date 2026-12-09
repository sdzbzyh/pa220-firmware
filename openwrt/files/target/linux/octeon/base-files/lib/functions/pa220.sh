#!/bin/sh
#
# PA-220 eMMC helpers (sdzbzyh build). Sourced by sysupgrade
# (lib/upgrade/platform.sh, also inside the stage2 ramfs), pa220-install,
# pa220-boot, board.d and uci-defaults. Only defines functions.
#
# Nothing here assumes a fixed partition table. The disk is scanned
# (sysfs start/size + the first 2 KiB of every partition: ELF, ext2/3/4
# superblock with its label, FAT, all zero) and the OpenWrt system is
# found by what is on it:
#
#   root  an ext4 partition labelled "rootfs" (pa220-install, sysupgrade
#         and the original pa220-install all create it like that). When
#         the system runs from the disk, the root is simply the running
#         partition (root=/dev/mmcblk0pN).
#   boot  only in the original split layout: an ext2/3/4 partition
#         labelled "boot" holding /vmlinux.oct3-mp.
#
# Layouts derived from that:
#   inroot  the kernel lives inside the root: <root>:/boot/vmlinux.oct3-mp
#           (any partition number; PAN-OS table kept with OpenWrt in p3,
#           a whole-disk install in p1, ...). Device compat version 3.0.
#   split   boot partition + root partition (original pa220-install).
#           Device compat version 2.0.
# Every other partition is somebody else's (PAN-OS, data, ...) and is
# never written by these functions.
#
# The kernel command line is baked into the ELF ("CMDLINE:-root=/dev/
# mmcblk0pN ...", the leading '-' makes the kernel ignore U-Boot's
# arguments), so before a kernel is written its partition digit is set to
# the partition it is going to run from (U-Boot's pa220boot does the same
# in RAM at boot).
#
# Overridable for host tests: PA220_SYSBLOCK, PA220_CMDLINE_FILE,
# PA220_DISK, PA220_BOOTMNT, PA220_TMP, PA220_MOUNTS, PA220_FW_ENV_CONFIG.

PA220_DISK=${PA220_DISK:-/dev/mmcblk0}
PA220_SYSBLOCK=${PA220_SYSBLOCK:-/sys/block/mmcblk0}
PA220_CMDLINE_FILE=${PA220_CMDLINE_FILE:-/proc/cmdline}
PA220_KERNEL_NAME=vmlinux.oct3-mp
PA220_CMDLINE_NEEDLE='CMDLINE:-root=/dev/mmcblk0p'
PA220_ROOT_LABEL=rootfs
PA220_BOOT_LABEL=boot
# U-Boot 2013 ext4 reads 32-byte group descriptors: no 64bit. The other
# two are not understood by its journal/inode code either.
PA220_MKFS_OPTS='-O ^64bit,^metadata_csum,^orphan_file'
PA220_LOADADDR=0x21000000
PA220_BOOT_TAIL='bootoctlinux 0x21000000 numcores=4 endbootargs'
# PAN-OS factory table, only used to name things in messages
PA220_PANOS_P3_START=8004032
PA220_PANOS_P3_SECTORS=8000064

pa220_log() {
	echo "pa220: $*"
}

pa220_partdev() { # pa220_partdev <N>
	echo "${PA220_DISK}p$1"
}

# pa220_part_attr <N> <start|size>
pa220_part_attr() {
	cat "$PA220_SYSBLOCK/mmcblk0p$1/$2" 2>/dev/null
}

# pa220_parts -> partition numbers, ascending
pa220_parts() {
	local d
	for d in "$PA220_SYSBLOCK"/mmcblk0p*; do
		[ -e "$d/start" ] || continue
		echo "${d##*mmcblk0p}"
	done | sort -n
}

# pa220_probe <dev> -> "<type> <label>" from the first 2 KiB.
# type: elf ext2 ext3 ext4 vfat empty other unreadable; label "-" if none
pa220_probe() {
	local h
	h=$(dd if="$1" bs=2048 count=1 2>/dev/null | hexdump -v -e '1/1 "%02x"')
	[ ${#h} -ge 4096 ] || { echo "unreadable -"; return 0; }
	echo "$h" | awk '
	function b(o) { return substr($0, 2 * o + 1, 2) }
	function n(o,   x, i, v) {
		x = b(o); v = 0
		for (i = 1; i <= 2; i++) v = v * 16 + index("0123456789abcdef", substr(x, i, 1)) - 1
		return v
	}
	function le32(o) { return n(o) + n(o + 1) * 256 + n(o + 2) * 65536 + n(o + 3) * 16777216 }
	function bit(v, m) { return int(v / m) % 2 }
	function label(o, len,   s, i, c) {
		s = ""
		for (i = 0; i < len; i++) {
			c = n(o + i)
			if (c == 0) break
			if (c < 33 || c > 126) c = 95
			s = s sprintf("%c", c)
		}
		return s == "" ? "-" : s
	}
	{
		if (b(0) b(1) b(2) b(3) == "7f454c46") { print "elf -"; exit }
		if (b(1080) b(1081) == "53ef") {
			compat = le32(1116); incompat = le32(1120)
			if (bit(incompat, 64) || bit(incompat, 128) || bit(incompat, 512)) t = "ext4"
			else if (bit(compat, 4)) t = "ext3"
			else t = "ext2"
			print t, label(1144, 16); exit
		}
		if (b(510) b(511) == "55aa" && (substr($0, 165, 10) == "4641543332" || substr($0, 109, 8) == "46415431")) {
			print "vfat -"; exit
		}
		if ($0 ~ /^0+$/) { print "empty -"; exit }
		print "other -"
	}'
}

# pa220_scan -> one line per partition: "<N> <start> <sectors> <type> <label>"
# (type "extended" for the container of logical partitions)
pa220_scan() {
	local n start size tl
	for n in $(pa220_parts); do
		start=$(pa220_part_attr "$n" start)
		size=$(pa220_part_attr "$n" size)
		if [ "${size:-0}" -le 2 ]; then
			tl="extended -"
		else
			tl=$(pa220_probe "$(pa220_partdev "$n")")
		fi
		echo "$n $start $size $tl"
	done
}

# pa220_find_label <type-regex> <label> -> partition numbers carrying it
pa220_find_label() {
	pa220_scan | awk -v t="^($1)\$" -v l="$2" '$4 ~ t && $5 == l { print $1 }'
}

# pa220_unique <list...> -> the only element, fails for zero or several
pa220_unique() {
	[ $# -eq 1 ] && echo "$1"
}

# pa220_running_root -> partition number the running system was booted
# with (root=/dev/mmcblk0pN), or "ram" when / is a RAM filesystem.
pa220_running_root() {
	local cmdline r
	case "$(awk '$2 == "/" { t = $3 } END { print t }' "${PA220_MOUNTS:-/proc/mounts}" 2>/dev/null)" in
	rootfs|ramfs|tmpfs) echo ram; return 0 ;;
	esac
	read -r cmdline < "$PA220_CMDLINE_FILE" || return 1
	case "$cmdline" in
	*root=/dev/mmcblk0p*)
		r=${cmdline##*root=/dev/mmcblk0p}
		r=${r%% *}
		case "$r" in
		[1-9]) echo "$r"; return 0 ;;
		esac
		;;
	esac
	return 1
}

# pa220_root_part -> the OpenWrt root partition: the running one, or (RAM
# image) the only ext4 partition labelled rootfs
pa220_root_part() {
	local r
	r=$(pa220_running_root) || return 1
	if [ "$r" = ram ]; then
		# shellcheck disable=SC2046
		pa220_unique $(pa220_find_label ext4 "$PA220_ROOT_LABEL")
		return
	fi
	[ -e "$PA220_SYSBLOCK/mmcblk0p$r" ] || return 1
	echo "$r"
}

# pa220_boot_part <root> -> the split layout's boot partition, if any
pa220_boot_part() {
	local b
	# shellcheck disable=SC2046
	b=$(pa220_unique $(pa220_find_label 'ext2|ext3|ext4' "$PA220_BOOT_LABEL")) || return 1
	[ "$b" != "$1" ] && echo "$b"
}

# pa220_layout -> inroot|split|unknown, returns 0 for a known one
pa220_layout() {
	local r b
	r=$(pa220_root_part) || { echo unknown; return 1; }
	# Running from disk with the kernel inside our own root (and /boot not
	# a separate mount): inroot, whatever labels other partitions carry --
	# a foreign ext partition that happens to be called "boot" (PAN-OS?)
	# must never be taken for ours, mounted or written.
	if [ "$(pa220_running_root)" = "$r" ] &&
	   ! awk '$2 == "/boot" { f = 1 } END { exit !f }' "${PA220_MOUNTS:-/proc/mounts}" 2>/dev/null &&
	   [ -s "${PA220_LIVEROOT:-}/boot/$PA220_KERNEL_NAME" ]; then
		echo inroot
		return 0
	fi
	b=$(pa220_boot_part "$r") || { echo inroot; return 0; }
	# From RAM (sysupgrade stage2, the installer) nothing on the eMMC is
	# mounted: look into the "boot" candidate read-only (no journal replay)
	# -- without our kernel it is not ours.
	if [ "$(pa220_running_root)" = ram ]; then
		pa220_has_kernel "$b"
		[ $? = 1 ] && { echo inroot; return 0; }
	fi
	echo split
}

# pa220_mount_new <dev> <dir>: mount the freshly made root read-write. In
# sysupgrade stage2 the old root was only lazily unmounted; should its
# superblock still be alive, the mount fails with EBUSY for a moment --
# retried. If it never works the partition is already formatted: say how
# to recover instead of just failing.
pa220_mount_new() {
	local i
	for i in 1 2 3 4 5; do
		mount -t ext4 "$1" "$2" 2>/dev/null && return 0
		sync
		echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
		sleep 2
	done
	pa220_log "cannot mount the new filesystem on $1 (formatted, still empty)."
	pa220_log "Recovery: U-Boot web UI -> Initramfs -> boot the RAM image, then run pa220-install."
	return 1
}

# pa220_has_kernel <N>: 0 = partition N holds /vmlinux.oct3-mp (the split
# boot partition), 1 = it does not, 2 = it could not be mounted. Mounted
# read-only without journal replay: nothing is written to it.
pa220_has_kernel() {
	local m=${PA220_TMP:-/tmp}/pa220-probe.$$ rc=1
	mkdir -p "$m"
	mount -o ro,noload "$(pa220_partdev "$1")" "$m" 2>/dev/null || { rmdir "$m" 2>/dev/null; return 2; }
	[ -f "$m/$PA220_KERNEL_NAME" ] && rc=0
	umount "$m"
	rmdir "$m" 2>/dev/null
	return $rc
}

# pa220_rootdev -> device of the OpenWrt root
pa220_rootdev() {
	local r
	r=$(pa220_root_part) || return 1
	pa220_partdev "$r"
}

# pa220_panos_table: partition 3 sits in the PAN-OS factory slot
pa220_panos_table() {
	[ "$(pa220_part_attr 3 start)" = "$PA220_PANOS_P3_START" ] &&
	[ "$(pa220_part_attr 3 size)" = "$PA220_PANOS_P3_SECTORS" ]
}

# pa220_bootcmd <N> -> U-Boot bootcmd for an inroot system in partition N
# (same form as the U-Boot boot manager writes; falls back to the .bak)
pa220_bootcmd() {
	echo "ext4load mmc 0:$1 $PA220_LOADADDR /boot/$PA220_KERNEL_NAME || ext4load mmc 0:$1 $PA220_LOADADDR /boot/$PA220_KERNEL_NAME.bak; $PA220_BOOT_TAIL"
}

# pa220_bootcmd_kind <bootcmd> <N> -> kernel|pa220boot|custom|none
pa220_bootcmd_kind() {
	case "$1" in
	"") echo none ;;
	"$(pa220_bootcmd "$2")"|"ext4load mmc 0:$2 $PA220_LOADADDR /boot/$PA220_KERNEL_NAME && $PA220_BOOT_TAIL") echo kernel ;;
	"pa220boot mmc 0:$2"|"pa220boot mmc 0:$2 /boot/$PA220_KERNEL_NAME") echo pa220boot ;;
	*) echo custom ;;
	esac
}

# ---- U-Boot environment (fw_printenv/fw_setenv, SPI 0xe00000/0xe10000) ----

# pa220_env_ok: the tools exist and the environment reads back with a
# valid CRC (never write over an environment the tool did not understand)
pa220_env_ok() {
	local err
	command -v fw_printenv >/dev/null || return 1
	[ -s "${PA220_FW_ENV_CONFIG:-/etc/fw_env.config}" ] || return 1
	err=$(fw_printenv 2>&1 >/dev/null) || return 1
	case "$err" in
	*"Bad CRC"*|*"default environment"*) return 1 ;;
	esac
	return 0
}

pa220_env_get() {
	fw_printenv -n "$1" 2>/dev/null
}

# pa220_env_set <name> [value]: set (or delete) and read back
pa220_env_set() {
	if [ $# -ge 2 ]; then
		fw_setenv "$1" "$2" || return 1
		[ "$(pa220_env_get "$1")" = "$2" ]
	else
		fw_setenv "$1" || return 1
		[ -z "$(pa220_env_get "$1")" ]
	fi
}

# ---- kernel ----

# pa220_kernel_root <elf> -> "<offset> <digit>": offset of the partition
# digit after the one and only "CMDLINE:-root=/dev/mmcblk0p". Fails when
# the needle is missing, appears more than once or is not followed by a
# digit 1-9 and a space.
pa220_kernel_root() {
	local res off dig
	res=$(busybox strings -t d -n 8 "$1" 2>/dev/null | awk -v n="$PA220_CMDLINE_NEEDLE" '
		{
			s = $0
			sub(/^ *[0-9]+ /, "", s)
			off = $1
			while ((i = index(s, n)) > 0) {
				c++
				pos = off + i - 1 + length(n)
				d = substr(s, i + length(n), 1)
				sp = substr(s, i + length(n) + 1, 1)
				off = off + i - 1 + length(n)
				s = substr(s, i + length(n))
			}
		}
		END {
			if (c == 1 && d ~ /^[1-9]$/ && sp == " ") print pos, d
			else exit 1
		}') || return 1
	off=${res% *}
	dig=${res#* }
	# cross-check with the bytes themselves
	[ "$(dd if="$1" bs=1 skip=$((off - ${#PA220_CMDLINE_NEEDLE})) count=$((${#PA220_CMDLINE_NEEDLE} + 1)) 2>/dev/null)" = \
	  "$PA220_CMDLINE_NEEDLE$dig" ] || return 1
	echo "$off $dig"
}

# pa220_kernel_set_root <elf> <N>: set the root partition digit in place
pa220_kernel_set_root() {
	local file=$1 want=$2 res off dig
	case "$want" in [1-9]) ;; *) return 1 ;; esac
	res=$(pa220_kernel_root "$file") || {
		pa220_log "$file: no unique ${PA220_CMDLINE_NEEDLE}N in the kernel command line"
		return 1
	}
	off=${res% *}
	dig=${res#* }
	[ "$dig" = "$want" ] && return 0
	printf '%s' "$want" | dd of="$file" bs=1 seek="$off" conv=notrunc 2>/dev/null || return 1
	[ "$(pa220_kernel_root "$file")" = "$off $want" ] || {
		pa220_log "$file: command line patch did not verify"
		return 1
	}
	pa220_log "kernel command line root=/dev/mmcblk0p$dig -> p$want (offset $off)"
}

pa220_tar_board_dir() {
	local d
	d=$(tar tf "$1" 2>/dev/null | grep -m 1 '^sysupgrade-.*/$')
	echo "${d%/}"
}

# NB: also runs in the sysupgrade stage2 ramfs, which carries only the
# upstream tool list (dd, hexdump, tar, awk, ... -- no head); keep to it
pa220_hex() {
	hexdump -v -e '1/1 "%02x"'
}

# pa220_image_check <tar>: kernel ELF with a patchable command line, ext4
# root as .tar.gz (the format both installers and sysupgrade unpack)
pa220_image_check() {
	local tar_file=$1 dir k
	dir=$(pa220_tar_board_dir "$tar_file")
	[ -n "$dir" ] || { echo "Not a sysupgrade tar."; return 1; }
	[ "$(tar xf "$tar_file" "$dir/kernel" -O 2>/dev/null | dd bs=1 count=4 2>/dev/null | pa220_hex)" = 7f454c46 ] || {
		echo "The upgrade image has no valid kernel."
		return 1
	}
	[ "$(tar xf "$tar_file" "$dir/root" -O 2>/dev/null | dd bs=1 count=2 2>/dev/null | pa220_hex)" = 1f8b ] || {
		echo "Use the *-targz-sysupgrade.tar image on the PA-220 (ext4 root), not the squashfs one."
		return 1
	}
	k=${PA220_TMP:-/tmp}/pa220-check-kernel
	tar xf "$tar_file" "$dir/kernel" -O > "$k" 2>/dev/null
	pa220_kernel_root "$k" >/dev/null || {
		rm -f "$k"
		echo "The kernel has no single ${PA220_CMDLINE_NEEDLE}N command line; it can not be pointed at its partition."
		return 1
	}
	rm -f "$k"
}

# pa220_check_image <tar>: sysupgrade image check for the PA-220
pa220_check_image() {
	local layout root
	layout=$(pa220_layout) || {
		echo "No OpenWrt root found on the eMMC (running root=/dev/mmcblk0pN, or one ext4 partition labelled $PA220_ROOT_LABEL). Use pa220-install from the RAM image."
		return 1
	}
	root=$(pa220_root_part)
	pa220_image_check "$1" || return 1
	echo "PA-220: $layout layout, OpenWrt root p$root$( [ "$layout" = split ] && echo ", boot p$(pa220_boot_part "$root")")"
	return 0
}

# pa220_write_kernel <src> <dst>: copy and read back
pa220_write_kernel() {
	cp "$1" "$2.new" && sync || return 1
	[ "$(busybox sha256sum < "$1" | cut -d' ' -f1)" = "$(busybox sha256sum < "$2.new" | cut -d' ' -f1)" ] || {
		rm -f "$2.new"
		return 1
	}
	mv "$2.new" "$2"
}

# pa220_install_inroot <tar> <N> [settings.tgz]: (re)create partition N as
# the OpenWrt root with the kernel at /boot, plus a second copy of the same
# kernel as .bak (U-Boot falls back to it when the first one does not load;
# pa220_once=bakN boots it). Writes nothing else.
#
# .bak is deliberately NOT the previous kernel: the root filesystem is
# recreated here, and an older kernel loading this build's modules (same
# version string, different build) crashes -- seen on the device with r12:
# the author's kernel + r12 modules, af_key, kernel panic at 23 s.
pa220_install_inroot() {
	local tar_file=$1 n=$2 settings=$3 dir part
	local t=${PA220_TMP:-/tmp}
	local knew=$t/pa220-kernel.new
	local newroot=$t/pa220-newroot

	part=$(pa220_partdev "$n")
	dir=$(pa220_tar_board_dir "$tar_file")
	[ -n "$dir" ] || return 1
	tar xf "$tar_file" "$dir/kernel" -O > "$knew" || return 1
	[ -s "$knew" ] || { pa220_log "kernel extraction failed"; return 1; }
	pa220_kernel_set_root "$knew" "$n" || return 1

	pa220_log "formatting $part (ext4, $PA220_MKFS_OPTS) and unpacking the root filesystem"
	# shellcheck disable=SC2086
	mkfs.ext4 -F -q -L "$PA220_ROOT_LABEL" $PA220_MKFS_OPTS "$part" || return 1
	mkdir -p "$newroot"
	pa220_mount_new "$part" "$newroot" || return 1
	tar xf "$tar_file" "$dir/root" -O | tar xzf - -C "$newroot" || {
		pa220_log "unpacking the root filesystem failed"
		umount "$newroot"
		return 1
	}
	mkdir -p "$newroot/boot"
	pa220_log "writing the kernel to $part:/boot/$PA220_KERNEL_NAME"
	pa220_write_kernel "$knew" "$newroot/boot/$PA220_KERNEL_NAME" || {
		pa220_log "kernel write failed"
		umount "$newroot"
		return 1
	}
	pa220_write_kernel "$knew" "$newroot/boot/$PA220_KERNEL_NAME.bak" ||
		pa220_log "warning: no .bak copy of the kernel (write failed)"
	[ -n "$settings" ] && cp "$settings" "$newroot/sysupgrade.tgz"
	sync
	umount "$newroot"
	rm -f "$knew"
	return 0
}

# pa220_upgrade_split <tar> <boot N> <root N>: original pa220-install layout
pa220_upgrade_split() {
	local tar_file=$1 bn=$2 rn=$3 dir boot root
	local t=${PA220_TMP:-/tmp}
	local knew=$t/pa220-kernel.new newroot=$t/pa220-newroot
	local bm=${PA220_BOOTMNT:-/boot}

	boot=$(pa220_partdev "$bn")
	root=$(pa220_partdev "$rn")
	dir=$(pa220_tar_board_dir "$tar_file")
	tar xf "$tar_file" "$dir/kernel" -O > "$knew" || return 1
	[ -s "$knew" ] || { pa220_log "kernel extraction failed"; return 1; }
	pa220_kernel_set_root "$knew" "$rn" || return 1

	pa220_has_kernel "$bn" || {
		pa220_log "$boot is labelled $PA220_BOOT_LABEL but has no /$PA220_KERNEL_NAME, not touching it"
		return 1
	}
	mkdir -p "$bm"
	mount "$boot" "$bm" || return 1
	# .bak = a copy of the new kernel, not the old one (see
	# pa220_install_inroot: the root is recreated below)
	pa220_write_kernel "$knew" "$bm/$PA220_KERNEL_NAME" || { umount "$bm"; return 1; }
	pa220_write_kernel "$knew" "$bm/$PA220_KERNEL_NAME.bak" ||
		pa220_log "warning: no .bak copy of the kernel (write failed)"
	sync
	umount "$bm"

	pa220_log "formatting $root and unpacking the root filesystem"
	mkfs.ext4 -F -q -L "$PA220_ROOT_LABEL" "$root" || return 1
	mkdir -p "$newroot"
	pa220_mount_new "$root" "$newroot" || return 1
	tar xf "$tar_file" "$dir/root" -O | tar xzf - -C "$newroot" || {
		umount "$newroot"
		return 1
	}
	mkdir -p "$newroot/boot"
	sync
	umount "$newroot"
	rm -f "$knew"
	return 0
}

# pa220_do_upgrade <tar>: sysupgrade (stage2) -- rewrites only the OpenWrt
# partition(s) found by pa220_layout
pa220_do_upgrade() {
	local tar_file=$1 layout root boot
	layout=$(pa220_layout) || { pa220_log "no OpenWrt root found on the eMMC"; return 1; }
	root=$(pa220_root_part)
	pa220_log "eMMC: $layout layout, OpenWrt root p$root"
	case "$layout" in
	inroot) pa220_install_inroot "$tar_file" "$root" ;;
	split)
		boot=$(pa220_boot_part "$root")
		pa220_upgrade_split "$tar_file" "$boot" "$root"
		;;
	esac
}

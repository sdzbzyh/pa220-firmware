#!/bin/sh
# Host test for openwrt/.../etc/hotplug.d/block/20-pa220-usb-mount
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
s=$repo/openwrt/files/target/linux/octeon/base-files/etc/hotplug.d/block/20-pa220-usb-mount
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin" "$t/sys" "$t/dev/usb3/3-1/host0/block/sda/sda1" "$t/dev/ata/block/sdb" "$t/dev/usb3/3-2/block/sdc" "$t/mnt"
for a in sh awk sed grep ls mkdir rmdir readlink cat touch tail mv rm; do ln -s "$bb" "$t/bin/$a"; done
cp "$repo/tests/host/pa220-feeds/fake-uci" "$t/bin/uci"
ln -s "$t/dev/usb3/3-1/host0/block/sda" "$t/sys/sda"
ln -s "$t/dev/usb3/3-1/host0/block/sda/sda1" "$t/sys/sda1"
ln -s "$t/dev/ata/block/sdb" "$t/sys/sdb"
ln -s "$t/dev/usb3/3-2/block/sdc" "$t/sys/sdc"
: > "$t/mounts"
cat > "$t/bin/block" <<'B'
#!/bin/sh
case "$2" in
/dev/sda1) echo '/dev/sda1: UUID="x" LABEL="SSD" TYPE="ntfs"' ;;
/dev/sdb) echo '/dev/sdb: TYPE="ext4"' ;;
/dev/sdc) echo '/dev/sdc: TYPE="vfat"' ;;
esac
B
cat > "$t/bin/mount" <<'M'
#!/bin/sh
echo "mount $*" >> "$T/log"
while [ $# -gt 2 ]; do shift; done
echo "$1 $2 x rw 0 0" >> "$T/mounts"
M
cat > "$t/bin/umount" <<'U'
#!/bin/sh
echo "umount $*" >> "$T/log"
grep -v " $2 " "$T/mounts" > "$T/m.t"; cat "$T/m.t" > "$T/mounts"
U
printf '#!/bin/sh\n:\n' > "$t/bin/logger"
chmod +x "$t/bin/block" "$t/bin/mount" "$t/bin/umount" "$t/bin/logger"
export PATH=$t/bin T=$t UCI_DB=$t/uci PA220_SYS_BLOCK=$t/sys PA220_MNT=$t/mnt PA220_MOUNTS=$t/mounts
fail=0
ok() { echo "ok   $1"; }
no() { echo "FAIL $1"; fail=1; }
ev() { ACTION=$1 DEVNAME=$2 DEVTYPE=$3 "$bb" sh "$s"; }
ev add sda disk
[ ! -s "$t/log" ] && ok "USB disk with partitions: left to its partitions" || no "USB disk with partitions: left to its partitions"
ev add sda1 partition
grep -q "mount -t ntfs3 -o noatime /dev/sda1 $t/mnt/sda1" "$t/log" && ok "USB partition, ntfs -> ntfs3 on /mnt/sda1" || no "USB partition, ntfs -> ntfs3 on /mnt/sda1"
: > "$t/log"; ev add sda1 partition
[ ! -s "$t/log" ] && ok "already mounted: nothing" || no "already mounted: nothing"
ev add sdb disk
grep -q sdb "$t/log" && no "non-USB sd device ignored" || ok "non-USB sd device ignored"
ev add mmcblk0p2 partition
grep -q mmcblk "$t/log" && no "eMMC ignored" || ok "eMMC ignored"
ev add sdc disk
grep -q "mount -t vfat -o noatime /dev/sdc" "$t/log" && ok "USB disk without partition table" || no "USB disk without partition table"
ev remove sda1 partition
grep -q "umount -l $t/mnt/sda1" "$t/log" && [ ! -d "$t/mnt/sda1" ] && ok "remove: unmounted, dir gone" || no "remove: unmounted, dir gone"
echo "/dev/sdc /srv/usb x rw 0 0" > "$t/mounts"; : > "$t/log"
ev remove sdc disk
[ ! -s "$t/log" ] && ok "remove: a mount configured elsewhere is left to block" || no "remove: a mount configured elsewhere is left to block"
: > "$t/mounts"; uci set pa220.defaults.usb_automount=0; : > "$t/log"
ev add sda1 partition
[ ! -s "$t/log" ] && ok "usb_automount=0: off" || no "usb_automount=0: off"
exit $fail

#!/bin/sh
# Host test for openwrt/.../usr/sbin/pa220-octeon with a fake devmem and a
# fake /proc, /sys (busybox sh).
set -e
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
s=$repo/openwrt/files/target/linux/octeon/base-files/usr/sbin/pa220-octeon
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin"; for a in sh sed cat grep printf; do ln -s "$bb" "$t/bin/$a"; done
fake() {
	# $1 = DAT2, $2 = DAT3, $3 = RNM_CTL_STATUS (empty = read fails)
	cat > "$t/bin/devmem" <<D
#!/bin/sh
[ "\$2" = 64 ] || exit 1
case "\$1" in
0x1180000001410) v='$1' ;; 0x1180000001418) v='$2' ;; 0x1180040000000) v='$3' ;; *) exit 1 ;;
esac
[ -n "\$v" ] || exit 1
echo "\$v"
D
	chmod +x "$t/bin/devmem"
}
run() { PATH=$t/bin PA220_OCTEON_SYSROOT=$t "$bb" sh "$s" "$@"; }
fail=0
chk() { echo "$out" | grep -qF "$(printf "$1")" && echo "ok   $2" || { echo "FAIL $2"; fail=1; }; }

mkdir -p "$t/proc" "$t/sys/class/misc/hw_random"
printf 'name         : cbc(aes)\ndriver       : octeon-aes\n\nname         : sha256\ndriver       : octeon-sha256\n' > "$t/proc/crypto"
echo octeon_rng > "$t/sys/class/misc/hw_random/rng_current"
for c in 0 1; do
	d=$t/sys/devices/system/cpu/cpu$c/power_throttle; mkdir -p "$d"
	echo 100 > "$d/percentage"; echo 100 > "$d/default"
done

# full chip: crypto on, RAID on, chip id 0x12; DAT3 has EMA0 (top bits) set,
# NOZIP, HFA cluster mask 1, full L2
fake 0x0000000100120000 0xFC00020002000000 0x0000000000000003
out=$(run --tsv); echo "$out"
chk 'fuse\tcrypto\ton\tAES/DES/SHA enabled' "crypto enabled"
chk 'fuse\tmultiplier\ton' "multiplier"
chk 'fuse\tllm\ton' "llm"
chk 'fuse\traid\ton' "raid"
chk 'fuse\tchip_id\t18' "chip id"
chk 'fuse\thfa\ton\tHFA/DFA regex engine (NODFA_DTE), DFA_INFO_CLM 0x1' "hfa + clm (bits above 32)"
chk 'fuse\tmodel\tCN7130-AAP' "model AAP"
chk 'fuse\tzip\toff\tNOZIP fuse' "nozip"
chk 'fuse\tl2\t512 KB, 4-way\tL2C_CRIP=0' "l2 full (top bits set do not overflow)"
chk 'kernel\tocteon-aes\tloaded' "proc/crypto aes"
chk 'kernel\tocteon-sha256\tloaded' "proc/crypto sha256"
chk 'kernel\thw_random\tocteon_rng' "rng"
chk 'throttle\tcpu1\t100%%\tdefault 100%%' "throttle sysfs"

# dormant crypto, locked; short devmem output (no leading zeros); crippled L2
fake 0x500000000 0x0000000200000000 0x0
out=$(run --tsv)
chk 'fuse\tcrypto\toff\tdormant, locked' "dormant locked"
chk 'fuse\traid\ton' "raid with short value"
chk 'fuse\tl2\t256 KB, 2-way' "l2 crippled"
fake 0x500000000 0x0 0x200
out=$(run --tsv)
chk 'fuse\tcrypto\ton\tdormant, unlocked' "dormant unlocked (EER_VAL)"

# Authentik, no multiplier, no HFA
fake 0x000000040C000000 0x0000000001000000 0x0
out=$(run --tsv)
chk 'fuse\tcrypto\toff\tAuthentik' "authentik"
chk 'fuse\tmultiplier\toff' "nomul"
chk 'fuse\tllm\ton' "cp2 bit 28 clear"
chk 'fuse\tmodel\tCN7130-CP' "model CP"
chk 'fuse\thfa\toff' "nodfa_dte"

# this PA-220 (r14 readings): CN7130-AAP, LLM fused off, RAID on
fake 0x0000000110020000 0x0000003808000000 0x0000000000000803
out=$(run --tsv)
chk 'fuse\tmodel\tCN7130-AAP' "device: AAP"
chk 'fuse\tcrypto\ton\tAES/DES/SHA enabled' "device: crypto"
chk 'fuse\thfa\ton' "device: hfa"
chk 'fuse\tllm\toff' "device: llm off"
chk 'fuse\traid\ton' "device: raid"
chk 'fuse\tl2\t512 KB, 4-way' "device: l2"
chk 'fuse\tchip_id\t2' "device: chip id"

# devmem fails; no throttle sysfs
fake '' '' ''
rm -rf "$t/sys/devices/system/cpu"
out=$(run --tsv)
chk 'fuse\tdat2\tunreadable' "dat2 unreadable"
chk 'fuse\tdat3\tunreadable' "dat3 unreadable"
chk 'throttle\tsysfs\tabsent' "no 965"
out=$(run --raw)
chk 'MIO_FUS_DAT2 unreadable' "raw unreadable"
fake 0x0000000100120000 0x0 0x3
out=$(run --raw)
chk 'MIO_FUS_DAT2 0000000100120000' "raw"
out=$(run); echo "$out"
chk 'fuse      crypto       on         AES/DES/SHA enabled' "text output"
[ $fail = 0 ] && echo "pa220-octeon: all ok" || { echo "pa220-octeon: FAILED"; exit 1; }

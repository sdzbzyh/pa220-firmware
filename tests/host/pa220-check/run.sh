#!/bin/sh
# Host test for usr/sbin/pa220-check and pa220-crypto with a fake /sys,
# /proc and fake ethtool/nft/uci/dmesg/fw_printenv (busybox sh).
set -e
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
bf=$repo/openwrt/files/target/linux/octeon/base-files
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin"
for a in sh sed cat grep printf awk tr cut wc readlink mktemp mv rm ls head tail; do ln -s "$bb" "$t/bin/$a"; done
fail=0
chk() { echo "$out" | grep -qF -- "$1" && echo "ok   $2" || { echo "FAIL $2"; echo "$out" | sed 's/^/     | /'; fail=1; }; }
nchk() { echo "$out" | grep -qF -- "$1" && { echo "FAIL $2"; fail=1; } || echo "ok   $2"; }

# ---- fake system ----
S=$t/root
mkdir -p "$S/etc" "$S/proc" "$S/dev" "$S/sys/bus/platform/drivers/octeon_ethernet" \
	"$S/sys/module/octeon_ethernet/parameters" "$S/sys/module/pa220/parameters" \
	"$S/sys/class/misc/hw_random" "$S/sys/devices/system/cpu/cpu0/power_throttle" \
	"$S/sys/devices/platform/pip"
printf 'sdzbzyh PA-220 OpenWrt\nlayer: abc1234\nauthor: 801717ba\n' > "$S/etc/pa220-build"
echo 'Linux version 6.12.112 (builder@ci) #0 SMP' > "$S/proc/version"
echo 'root=/dev/mmcblk0p3 rootwait' > "$S/proc/cmdline"
ln -s "$S/sys/bus/platform/drivers/octeon_ethernet" "$S/sys/devices/platform/pip/driver"
for i in 0 1 2 3 4 5 6 7 8; do
	mkdir -p "$S/sys/class/net/eth$i"
	ln -s "$S/sys/devices/platform/pip" "$S/sys/class/net/eth$i/device"
done
mkdir -p "$S/sys/class/net/br-lan" "$S/sys/class/net/lo"
echo 'link0=locked,resets:0 link1=locked,resets:1' > "$S/sys/module/pa220/parameters/qsgmii"
P=$S/sys/module/octeon_ethernet/parameters
echo Y > "$P/flow_offload"; echo Y > "$P/fastpath"
printf 'flows 12\nforwarded 123456\nmiss 7\n' > "$P/flow_stats"
printf 'forwarded 99\nports eth1 eth2\n' > "$P/fastpath_stats"
for d in aes-octeon cbc-aes-octeon ctr-aes-octeon ghash-octeon octeon-md5 octeon-sha1 octeon-sha256 octeon-sha512; do
	printf 'name         : x\ndriver       : %s\nmodule       : kernel\npriority     : 300\nselftest     : passed\n\n' "$d"
done > "$S/proc/crypto"
: > "$S/dev/crypto"	# a file, not a character device: "missing"
echo octeon_rng > "$S/sys/class/misc/hw_random/rng_current"
echo 196 > "$S/sys/devices/system/cpu/cpu0/power_throttle/percentage"
echo 70 > "$S/sys/devices/system/cpu/cpu0/power_throttle/default"
echo 'on irq 40 interrupts 3 events 4 spurious 0' > "$S/sys/module/pa220/parameters/link_irq_state"

cat > "$t/bin/ethtool" <<'E'
#!/bin/sh
case "$1" in
-S) printf 'NIC statistics:\n     rx_packets_hw: 10\n     rx_64: 4\n     rx_fcs_align_errors: 2\n     rx_ipd_dropped_packets: 1\n' ;;
-k) echo "hw-tc-offload: ${HWTC:-on}" ;;
esac
E
cat > "$t/bin/nft" <<'E'
#!/bin/sh
[ -n "$NFT" ] && printf '%b\n' "$NFT"
E
cat > "$t/bin/uci" <<'E'
#!/bin/sh
[ "$1" = -q ] && shift
case "$2" in
'firewall.@defaults[0].flow_offloading') echo 1 ;;
'firewall.@defaults[0].flow_offloading_hw') echo "${FH:-1}" ;;
'system.@system[0].zonename') echo Asia/Hong_Kong ;;
pa220.leds.right) echo 4 ;;
pa220.crypto.engine) [ -n "$CE" ] || exit 1; echo "$CE" ;;
*) exit 1 ;;
esac
E
cat > "$t/bin/fw_printenv" <<'E'
#!/bin/sh
[ "$2" = bootcmd ] && echo 'run pa220_boot'
[ "$2" = bootdelay ] && echo 3
exit 0
E
printf '#!/bin/sh\necho "fw4: Hardware flow offloading unavailable, falling back"\n' > "$t/bin/logread"
printf '#!/bin/sh\nexit 0\n' > "$t/bin/dmesg"
printf '#!/bin/sh\nprintf "temp\\ttmp421/0\\tCPU\\t45\\t°C\\n"\n' > "$t/bin/pa220-sensors"
(cd "$t/bin" && chmod +x ethtool nft uci fw_printenv logread dmesg pa220-sensors)
cp "$bf/usr/sbin/pa220-crypto" "$t/bin/pa220-crypto"

run() { PATH=$t/bin PA220_OCTEON_SYSROOT=$S PA220_CRYPTO_CNF=$t/devcrypto.cnf "$bb" sh "$bf/usr/sbin/pa220-check" "$@"; }

# hardware offload active
out=$(NFT='table inet fw4 {\n\tflowtable ft {\n\t\thook ingress priority filter\n\t\tdevices = { eth0, eth1 }\n\t\tflags offload\n\t}\n}' run || true); echo "$out" | sed "s/^/  | /"
chk 'ok   build: sdzbzyh PA-220 OpenWrt' "build stamp"
chk 'ok   9 OCTEON ports: eth0 eth1' "OCTEON ports found by driver link"
nchk 'br-lan' "bridge is not a port"
chk 'ok   963: QSGMII lanes locked' "963 lanes"
chk 'ok   967: ethtool -S eth0' "967 counters"
chk 'FCS errors + IPD drops since boot: 3' "967 error sum"
chk 'ok   966: driver has the routing/NAT fast path (flow_offload=Y)' "966 driver"
chk 'hw-tc-offload on: 9 of 9 ports' "hw-tc-offload count"
chk 'ok   fw4 flowtable with hardware offload: eth0, eth1' "flowtable offload"
chk 'flows 12 forwarded 123456' "flow counters"
chk 'ok   octeon-sha512 (self-test passed)' "crypto self-test"
chk 'FAIL /dev/crypto missing' "no cryptodev char device"
chk 'ok   hardware RNG: octeon_rng' "rng"
chk 'ok   965: power throttle sysfs (cpu0 100 % of the factory limit; percentage 196, default 70)' "965: POWLIM above the cap = 100 % of the factory limit"
chk '968: link interrupt: on irq 40 interrupts 3 events 4 spurious 0' "968 link interrupt state"
chk 'ok   pa220-sensors: 1 temperature lines' "sensors"
chk 'ok   U-Boot environment readable (bootcmd: run pa220_boot)' "uboot env"
chk 'time zone: Asia/Hong_Kong' "time zone"
chk 'right=4' "jack LED right"
chk 'pa220-check: ' "summary"

# fw4 fell back to software although hw offload is configured
out=$(NFT='table inet fw4 {\n\tflowtable ft {\n\t\tdevices = { eth0, wg0 }\n\t}\n}' run -q || true); echo "$out" | sed "s/^/  | /"
chk 'FAIL flow_offloading_hw=1 but fw4 fell back to software: fw4: Hardware flow offloading unavailable' "fallback reported"
nchk 'ok   ' "quiet mode: no ok lines"

# lane without lock, self-test failure, kernel without 966
echo 'link0=nolock:lane2,resets:5 link1=locked,resets:0' > "$S/sys/module/pa220/parameters/qsgmii"
sed -i 's/selftest     : passed/selftest     : unknown/' "$S/proc/crypto"
rm "$P/flow_stats"
out=$(run -q || true); echo "$out" | sed "s/^/  | /"
chk 'FAIL 963: QSGMII lane without lock: link0=nolock:lane2' "963 failure"
chk 'FAIL aes-octeon self-test unknown' "crypto self-test failure"
chk 'FAIL 966: no /sys/module/octeon_ethernet/parameters/flow_stats' "kernel without 966"
if run -q >/dev/null; then echo "FAIL exit status"; fail=1; else echo "ok   exit 1 on failures"; fi

# ---- pa220-crypto engine on/off on the OpenWrt devcrypto.cnf ----
cat > "$t/devcrypto.cnf" <<'E'
[devcrypto_sect]
# Leave this alone and configure algorithms with CIPERS/DIGESTS below
default_algorithms = ALL
#USE_SOFTDRIVERS = 2
CIPHERS=DES-CBC, DES-EDE3-CBC, AES-128-CBC, AES-192-CBC, AES-256-CBC, \
	AES-128-CTR, AES-192-CTR, AES-256-CTR
# keep me
DIGESTS = NONE
E
crun() { PATH=$t/bin PA220_OCTEON_SYSROOT=$S PA220_CRYPTO_CNF=$t/devcrypto.cnf "$bb" sh "$bf/usr/sbin/pa220-crypto" "$@"; }
out=$(crun status); echo "$out" | sed "s/^/  | /"
chk 'cbc-aes-octeon   yes' "crypto status: drivers"
chk 'OpenSSL devcrypto engine: off (loaded, uses no OCTEON driver)' "OpenWrt's devcrypto.cnf: engine off"
out=$(crun engine on); echo "$out" | sed "s/^/  | /"; out=$(cat "$t/devcrypto.cnf"); echo "$out" | sed "s/^/  | /"
chk 'USE_SOFTDRIVERS = 1' "engine on: soft drivers allowed"
chk 'CIPHERS = AES-128-CBC, AES-192-CBC, AES-256-CBC, AES-128-CTR, AES-192-CTR, AES-256-CTR' "engine on: AES only"
nchk 'DES-CBC' "engine on: DES dropped"
if grep -q "^$(printf '\t')AES" "$t/devcrypto.cnf"; then echo "FAIL engine on: continuation line left"; fail=1; else echo "ok   engine on: continuation line removed"; fi
chk '# keep me' "engine on: other lines kept"
chk 'default_algorithms = ALL' "engine on: section kept"
[ "$(grep -c '^DIGESTS' "$t/devcrypto.cnf")" = 1 ] && echo "ok   one DIGESTS line" || { echo "FAIL DIGESTS lines"; fail=1; }
out=$(crun status); chk 'on (AES-CBC/CTR through the COP2)' "status after engine on"
crun engine on >/dev/null; [ "$(grep -c '^CIPHERS' "$t/devcrypto.cnf")" = 1 ] && echo "ok   engine on twice: one CIPHERS line" || { echo "FAIL CIPHERS lines"; fail=1; }
crun engine off >/dev/null; out=$(cat "$t/devcrypto.cnf")
chk 'USE_SOFTDRIVERS = 0' "engine off"
out=$(crun status); chk 'off (loaded, uses no OCTEON driver)' "status after engine off"

# ---- 96-pa220-crypto-engine: on at first boot, a saved choice wins ----
printf '#!/bin/sh\nPATH=%s/bin PA220_OCTEON_SYSROOT=%s PA220_CRYPTO_CNF=%s/devcrypto.cnf exec %s sh %s/usr/sbin/pa220-crypto "$@"\n' \
	"$t" "$S" "$t" "$bb" "$bf" > "$t/crypto-wrap"; chmod +x "$t/crypto-wrap"
drun() { PATH=$t/bin PA220_CRYPTO=$t/crypto-wrap PA220_CRYPTO_CNF=$t/devcrypto.cnf "$bb" sh "$bf/etc/uci-defaults/96-pa220-crypto-engine"; }
drun; out=$(crun status); chk 'on (AES-CBC/CTR through the COP2)' "96: engine on by default (first boot)"
crun engine off >/dev/null; CE=off drun; out=$(crun status); chk 'off (loaded, uses no OCTEON driver)' "96: saved choice off is kept after an upgrade"
CE=on drun; out=$(crun status); chk 'on (AES-CBC/CTR through the COP2)' "96: saved choice on"
PA220_CRYPTO_CNF=$t/none drun && echo "ok   96: no devcrypto.cnf: nothing to do" || { echo "FAIL 96 without cnf"; fail=1; }

exit $fail

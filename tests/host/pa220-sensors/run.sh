#!/bin/sh
# Host test for openwrt/.../usr/sbin/pa220-sensors with a fake /sys and a
# fake devmem (busybox sh/awk).
set -e
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
s=$repo/openwrt/files/target/linux/octeon/base-files/usr/sbin/pa220-sensors
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin"; for a in sh awk sed cat basename printf readlink; do ln -s "$bb" "$t/bin/$a"; done
# fake devmem: reg 0x01 = 0x7f, 0x0a = 0x02 (supply 1 only), 0x0b = 0x10
cat > "$t/bin/devmem" <<'D'
#!/bin/sh
case "$1" in
0x1b040001) echo 0x7F ;; 0x1b04000a) echo 0x02 ;; 0x1b04000b) echo 0x10 ;; *) exit 1 ;;
esac
D
chmod +x "$t/bin/devmem"
i=$t/sys/bus/iio/devices/iio:device0; mkdir -p "$i"
echo max1139 > "$i/name"; echo 2 > "$i/in_voltage_scale"
# raw counts: ch0 425 (0.85 V), ch1 450, ch3 600, ch4 900, ch5 625 (2.5 V),
# ch6 825 (3.3 V), ch7 700 (2.8 V -> low), ch8 833, ch9 1000 (12 V),
# ch10 135 (1.62 V: input B with supply 2 not plugged in, as on the device)
set -- 0:425 1:450 3:600 4:900 5:625 6:825 7:700 8:833 9:1000 10:135
for p; do echo "${p#*:}" > "$i/in_voltage${p%%:*}_raw"; done
h=$t/sys/class/hwmon/hwmon0; mkdir -p "$h"
echo tmp421 > "$h/name"; echo 41250 > "$h/temp1_input"; echo 85500 > "$h/temp2_input"
echo 0 > "$h/temp2_fault"
# r13: the two LM75 (0x48, 0x49) through kmod-hwmon-lm75
for a in 48 49; do
	d=$t/sys/devices/platform/i2c/i2c-0/0-00$a; mkdir -p "$d/driver"
	ln -s "$d" "$t/sys/bus/i2c/devices/0-00$a" 2>/dev/null || { mkdir -p "$t/sys/bus/i2c/devices"; ln -s "$d" "$t/sys/bus/i2c/devices/0-00$a"; }
	hh=$t/sys/class/hwmon/hwmon$((a - 47)); mkdir -p "$hh"
	echo lm75 > "$hh/name"; ln -s "$d" "$hh/device"
done
echo 32500 > "$t/sys/class/hwmon/hwmon1/temp1_input"
echo 71000 > "$t/sys/class/hwmon/hwmon2/temp1_input"
mkdir -p "$t/sys/bus/i2c/devices/0-004c"
mkdir -p "$t/sys/module/pa220/parameters"
echo "link0=locked,resets:0 link1=locked,resets:1" > "$t/sys/module/pa220/parameters/qsgmii"
out=$(PATH=$t/bin PA220_SENSORS_SYSROOT=$t "$bb" sh "$s" --tsv)
echo "$out"
fail=0
chk() { echo "$out" | grep -qF "$(printf "$1")" && echo "ok   $2" || { echo "FAIL $2"; fail=1; }; }
chk 'volt\tv0_85\t0.85V\t0.850\tV\t0.76\t0.94\tok' "0.85V rail"
chk 'volt\tv2_5\t2.5V\t2.500\tV' "x2 divider"
chk 'volt\tv3_3sd\t3.3V SD\t2.800\tV\t2.97\t3.63\tlow' "low rail flagged"
chk 'volt\tv12a\t12V input A\t12.000' "x6 divider"
chk 'temp\ttmp421/temp1\tBoard (TMP421)\t41.2' "board temp"
chk 'temp\ttmp421/temp2\tCPU die (TMP421 remote diode)\t85.5\t°C\t80\t90\twarm' "core warm"
chk 'psu\tpsu1\tPower supply 1\t\t\t\t\tpresent' "psu1 present"
chk 'psu\tpsu2\tPower supply 2\t\t\t\t\tabsent' "psu2 absent"
chk 'volt\tv12b\t12V input B\t1.620\tV\t11.4\t12.6\tnopsu' "12V B without supply 2: nopsu, not low"
chk 'temp\tlm75/0x48\tBoard sensor 0x48 (LM75)\t32.5\t°C\t60\t70\tok' "lm75 0x48 via hwmon"
chk 'temp\tlm75/0x49\tBoard sensor 0x49 (LM75)\t71.0\t°C\t60\t70\thigh' "lm75 0x49 via hwmon, limit"
# --lm75 must not touch addresses a driver has (no i2cget here: would show absent)
out=$(PATH=$t/bin PA220_SENSORS_SYSROOT=$t "$bb" sh "$s" --tsv --lm75)
n=$(echo "$out" | grep -c 'lm75/0x48')
[ "$n" = 1 ] && echo "ok   --lm75 skips bound 0x48" || { echo "FAIL --lm75 skips bound 0x48 ($n)"; fail=1; }
# supply 2 plugged in: a low input B is an alarm again
sed -i 's/0x1b04000a) echo 0x02/0x1b04000a) echo 0x06/' "$t/bin/devmem"
out=$(PATH=$t/bin PA220_SENSORS_SYSROOT=$t "$bb" sh "$s" --tsv)
chk 'volt\tv12b\t12V input B\t1.620\tV\t11.4\t12.6\tlow' "12V B low with supply 2 present"
sed -i 's/0x1b04000a) echo 0x06/0x1b04000a) echo 0x02/' "$t/bin/devmem"
chk 'pgood\tpg_CAV\tPower good CAV\t\t\t\t\tok' "power good"
chk 'qsgmii\tlink1\tQSGMII link1\t1\tresets\t\t\tlocked' "qsgmii"
# board id 0x52: supplies unknown
sed -i 's/0x10 ;;/0x52 ;;/' "$t/bin/devmem"
out=$(PATH=$t/bin PA220_SENSORS_SYSROOT=$t "$bb" sh "$s" --tsv)
chk 'psu\tpsu1\tPower supply 1\t\t\t\t\tunknown' "id 0x52 -> unknown"
# exact kernel 963 output for a link that stayed unlocked
echo "link0=unchecked,resets:0 link1=nolock:lane0,resets:3" > "$t/sys/module/pa220/parameters/qsgmii"
out=$(PATH=$t/bin PA220_SENSORS_SYSROOT=$t "$bb" sh "$s" --tsv)
chk 'qsgmii\tlink0\tQSGMII link0\t0\tresets\t\t\tunchecked' "qsgmii unchecked"
chk 'qsgmii\tlink1\tQSGMII link1\t3\tresets\t\t\tnolock:lane0' "qsgmii nolock"
PATH=$t/bin PA220_SENSORS_SYSROOT=$t "$bb" sh "$s" | head -3
exit $fail

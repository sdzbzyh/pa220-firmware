#!/bin/sh
# Host test for usr/sbin/pa220-thermal with a fake hwmon and power
# throttle sysfs (busybox sh).
set -e
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
s=$repo/openwrt/files/target/linux/octeon/base-files/usr/sbin/pa220-thermal
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin"
for a in sh sed cat grep printf rm sleep; do ln -s "$bb" "$t/bin/$a"; done
printf '#!/bin/sh\nexit 1\n' > "$t/bin/uci"
printf '#!/bin/sh\necho "$*" >> "%s/log"\n' "$t" > "$t/bin/logger"
chmod +x "$t/bin/uci" "$t/bin/logger"
S=$t/root
H=$S/sys/class/hwmon/hwmon1
mkdir -p "$H" "$S/sys/class/hwmon/hwmon0"
echo lm75 > "$S/sys/class/hwmon/hwmon0/name"; echo 99000 > "$S/sys/class/hwmon/hwmon0/temp1_input"
echo tmp421 > "$H/name"; echo 0 > "$H/temp2_fault"
for c in 0 1 2 3; do
	d=$S/sys/devices/system/cpu/cpu$c/power_throttle; mkdir -p "$d"
	echo 196 > "$d/percentage"; echo 70 > "$d/default"; echo 0 > "$d/override"; echo 12 > "$d/maxthr"; echo 3 > "$d/minthr"
done
fail=0
run() { PATH=$t/bin PA220_OCTEON_SYSROOT=$S PA220_THERMAL_STATE=$t/state "$bb" sh "$s" "$@"; }
temp() { echo "$1" > "$H/temp2_input"; run once; }
pct() { cat "$S/sys/devices/system/cpu/cpu$1/power_throttle/percentage"; }
is() { if [ "$1" = "$2" ]; then echo "ok   $3"; else echo "FAIL $3 (got '$1', want '$2')"; fail=1; fi; }
# the fake sysfs keeps what is written: "d" stands for the default
temp 60000;  is "$(pct 0)" 196 "60 °C: untouched"
is "$(cat "$t/state" 2>/dev/null || echo none)" none "60 °C: no state"
temp 89600;  is "$(pct 2)" 56 "89.6 °C rounds to 90: level 1 (80 % of default 70 = 56 % of MAXPOW)"
is "$(cat "$S/sys/devices/system/cpu/cpu2/power_throttle/maxthr")" 255 "throttle range opened (maxthr 255)"
is "$(cat "$S/sys/devices/system/cpu/cpu2/power_throttle/minthr")" 0 "throttle range opened (minthr 0)"
temp 96000;  is "$(pct 3)" 42 "96 °C: level 2 (60 %)"
temp 101000; is "$(pct 0)" 35 "101 °C: level 3 (50 %)"
temp 97000;  is "$(pct 0)" 35 "97 °C: stays in level 3 (hysteresis)"
temp 94000;  is "$(pct 0)" 42 "94 °C: level 2"
out=$(run status); echo "$out" | grep -q 'cpu0: 60 % of the factory limit (percentage 42, default 70, of MAXPOW)' && echo "ok   status while limited: 60 %" || { echo "FAIL status while limited"; echo "$out"; fail=1; }
temp 88000;  is "$(pct 1)" 56 "88 °C: level 1 (90-5 < 88)"
temp 85000;  is "$(pct 1)" d "85 °C: back to default"
is "$(cat "$S/sys/devices/system/cpu/cpu1/power_throttle/maxthr") $(cat "$S/sys/devices/system/cpu/cpu1/power_throttle/minthr")" "12 3" "throttle range restored"
is "$(cat "$t/state")" 0 "state 0"
grep -q 'cores limited to 50 % power (level 3)' "$t/log" && echo "ok   logged" || { echo "FAIL log"; fail=1; }
echo 1 > "$H/temp2_fault"; echo 120000 > "$H/temp2_input"; run once
is "$(pct 0)" d "sensor fault: no action"
echo 0 > "$H/temp2_fault"
temp 100000; run restore; is "$(pct 0)" d "restore"
is "$(cat "$S/sys/devices/system/cpu/cpu0/power_throttle/maxthr")" 12 "restore: range back"
out=$(run status); echo "$out" | sed 's/^/  | /'
echo "$out" | grep -q 'CPU die: 100 °C' && echo "ok   status" || { echo "FAIL status"; fail=1; }
for c in 0 1 2 3; do echo 196 > "$S/sys/devices/system/cpu/cpu$c/power_throttle/percentage"; done
out=$(run status); echo "$out" | grep -q 'cpu0: 100 % of the factory limit (percentage 196, default 70, of MAXPOW)' && echo "ok   status after boot (POWLIM above the cap): 100 %" || { echo "FAIL status %"; echo "$out"; fail=1; }
echo 1 > "$S/sys/devices/system/cpu/cpu0/power_throttle/override"
out=$(run status); echo "$out" | grep -q 'cpu0: 280 % of the factory limit' && echo "ok   status with override: above the factory limit" || { echo "FAIL status override"; echo "$out"; fail=1; }
exit $fail

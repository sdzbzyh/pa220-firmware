#!/bin/sh
# Host test for openwrt/.../usr/sbin/pa220-tz (busybox sh, fake uci, fake
# geo-IP answers), uci-defaults 94-pa220-tz and 99-pa220-leds-default. zoneinfo.uc: LuCI openwrt-25.12 modules/luci-base/ucode.
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
s=$repo/openwrt/files/target/linux/octeon/base-files/usr/sbin/pa220-tz
t=$(mktemp -d); trap '/bin/rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin"
for a in sh awk sed grep cat dd mv rm touch sleep tr; do ln -s "$bb" "$t/bin/$a"; done
cp "$repo/tests/host/pa220-feeds/fake-uci" "$t/bin/uci"
printf '#!/bin/sh\n:\n' > "$t/bin/logger"
# fake fetch: answer per URL from $t/answers/<host>
cat > "$t/bin/fetch" <<'F'
#!/bin/sh
u=$(eval echo \${$#}); h=${u#*//}; h=${h%%/*}
[ -f "$T/answers/$h" ] || exit 4
cat "$T/answers/$h"
F
chmod +x "$t/bin/logger" "$t/bin/fetch"
mkdir -p "$t/answers"
export PATH=$t/bin T=$t UCI_DB=$t/uci PA220_FETCH=fetch PA220_ZONEINFO=$here/zoneinfo.uc PA220_TZ_STATE=$t/state PA220_TZ_NO_RELOAD=1 PA220_TZ_SLEEP=0
run() { "$bb" sh "$s" "$@"; }
fail=0
eq() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "  got:  $2"; echo "  want: $3"; fail=1; fi; }
zone() { echo "$(uci get system.@system[0].zonename) $(uci get system.@system[0].timezone)"; }

uci set system.@system[0].zonename=UTC; uci set system.@system[0].timezone=UTC
# first provider down, second answers JSON-ish garbage + zone, ...
echo '{"timezone":{"id":"Asia/Hong_Kong","abbr":"HKT"}}' > "$t/answers/ipwho.is"
run auto >/dev/null
eq "factory UTC -> zone from the first provider (JSON)" "$(zone)" "Asia/Hong_Kong HKT-8"
eq "applied recorded" "$(uci get pa220.tz.applied)" "Asia/Hong_Kong"
rm "$t/answers/ipwho.is"; echo 'Asia/Shanghai' > "$t/answers/ipapi.co"
run auto >/dev/null
eq "own earlier choice is updated (plain text, 2nd provider)" "$(zone)" "Asia/Shanghai CST-8"
rm "$t/answers/ipapi.co"; printf 'abbreviation: CET\ntimezone: Europe/Berlin\n' > "$t/answers/worldtimeapi.org"
run auto >/dev/null
eq "4th provider (key: value text)" "$(zone)" "Europe/Berlin CET-1CEST,M3.5.0,M10.5.0/3"
echo 'Mars/Olympus_Mons' > "$t/answers/ip-api.com"; rm "$t/answers/worldtimeapi.org"
run auto >/dev/null 2>&1 && echo "FAIL unknown zone must fail" && fail=1
eq "unknown zone: nothing changed" "$(zone)" "Europe/Berlin CET-1CEST,M3.5.0,M10.5.0/3"
eq "state failed" "$(cat "$t/state")" failed
echo "<html>Content/Type error</html>" > "$t/answers/ip-api.com"
run auto >/dev/null 2>&1; eq "html error page: nothing changed" "$(uci get system.@system[0].zonename)" "Europe/Berlin"
echo 'Asia/Tokyo' > "$t/answers/ip-api.com"
uci set system.@system[0].zonename=America/New_York; uci set system.@system[0].timezone=EST5EDT,M3.2.0,M11.1.0
out=$(run auto)
eq "zone chosen by hand: left alone" "$(uci get system.@system[0].zonename)" "America/New_York"
case "$out" in *"chosen by hand"*) echo "ok   ... and says so" ;; *) echo "FAIL ... and says so: $out"; fail=1 ;; esac
run enable >/dev/null
eq "enable: takes over" "$(zone)" "Asia/Tokyo JST-9"
run disable >/dev/null; echo 'Asia/Seoul' > "$t/answers/ip-api.com"
run auto >/dev/null
eq "disabled: left alone" "$(uci get system.@system[0].zonename)" "Asia/Tokyo"
uci set pa220.tz.auto=1
rm -f "$t/answers/"*; PA220_TZ_TRIES=3 run wait; rc=$?
eq "wait gives up after the tries" "$rc" 1
echo 'Pacific/Wake' > "$t/answers/ip-api.com"; uci set system.@system[0].zonename=UTC
PA220_TZ_TRIES=3 run wait; eq "wait: zone with <+12> quoting" "$(zone)" "Pacific/Wake <+12>-12"
eq "status --tsv" "$(run status --tsv | tr '\t\n' ':;')" "zone:Pacific/Wake;posix:<+12>-12;auto:on;last:done Pacific/Wake;"

# uci-defaults (they talk to /etc/config/pa220 only through uci; touch is harmless)
ud=$repo/openwrt/files/target/linux/octeon/base-files/etc/uci-defaults
: > "$UCI_DB"
"$bb" sh "$ud/94-pa220-tz" 2>/dev/null
eq "94: fresh install -> auto on" "$(uci get pa220.tz.auto)" 1
uci set pa220.tz.auto=0; "$bb" sh "$ud/94-pa220-tz" 2>/dev/null
eq "94: kept config (auto off) stays" "$(uci get pa220.tz.auto)" 0
ld() { "$bb" sh "$ud/99-pa220-leds-default"; }
: > "$UCI_DB"; ld
eq "leds-default: no leds section -> nothing" "$(cat "$UCI_DB")" ""
uci set pa220.leds=leds; uci set pa220.leds.right=6; ld
eq "leds-default: old default 6 -> 4" "$(uci get pa220.leds.right)" 4
uci set pa220.leds.right=6; ld
eq "leds-default: 6 chosen after the migration stays" "$(uci get pa220.leds.right)" 6
: > "$UCI_DB"; uci set pa220.leds=leds; uci set pa220.leds.right=1; ld
eq "leds-default: other choice stays" "$(uci get pa220.leds.right)" 1
eq "leds-default: marked done" "$(uci get pa220.leds.default_right)" 4
exit $fail

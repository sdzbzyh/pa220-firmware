#!/bin/sh
# Host test for openwrt/.../usr/sbin/pa220-pkgrestore and its apk commit
# hook: a whole "install packages -> sysupgrade -> first boot -> restore"
# cycle with a fake apk (busybox sh).
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
B=$repo/openwrt/files/target/linux/octeon/base-files
s=$B/usr/sbin/pa220-pkgrestore
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin" "$t/etc/apk" "$t/etc/pa220"
for a in sh awk sed cat grep cmp mv rm mkdir cp sort comm tr cut date wc tail head sleep printf touch; do ln -s "$bb" "$t/bin/$a"; done
cp "$repo/tests/host/pa220-feeds/fake-uci" "$t/bin/uci"
# hook as installed in the image, pointing at the script under test
sed "s|/usr/sbin/pa220-pkgrestore|$t/bin/pa220-pkgrestore|g" "$B/etc/apk/commit_hooks.d/pa220-packages.sh" > "$t/hook"
printf '#!/bin/sh\nexec %s sh %s "$@"\n' "$bb" "$s" > "$t/bin/pa220-pkgrestore"
chmod +x "$t/bin/pa220-pkgrestore" "$t/hook"
# fake apk: world file, packages listed in $t/missing are unknown,
# $t/offline = number of "apk update" calls that find nothing,
# $t/locked = number of calls that hit the lock
cat > "$t/bin/apk" <<'A'
#!/bin/sh
T=${FAKE_T:?}
W=$T/etc/apk/world
echo "apk $*" >> "$T/apk.calls"
if [ -s "$T/locked" ]; then
	n=$(cat "$T/locked"); echo $((n - 1)) > "$T/locked"; [ "$n" -gt 0 ] && { echo "ERROR: Unable to lock database: Resource temporarily unavailable"; exit 2; }
fi
cmd=$1; shift
case "$cmd" in
update)
	n=$(cat "$T/offline" 2>/dev/null || echo 0)
	if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$T/offline"; echo "ERROR: wget: exited with error 4"; echo "3 unavailable, 0 stale; 0 distinct packages available"; exit 3; fi
	echo "3 unavailable, 0 stale; 10004 distinct packages available"; exit 3 ;;
add)
	for p; do n=${p%%[=@]*}; grep -qx "$n" "$T/missing" 2>/dev/null && { echo "ERROR: unable to select packages:"; echo "  $n (no such package)"; exit 1; }; done
	for p; do grep -vx "$p" "$W" > "$W.t"; echo "$p" >> "$W.t"; mv "$W.t" "$W"; done ;;
del)
	for p; do grep -vx "$p" "$W" > "$W.t"; mv "$W.t" "$W"; done ;;
esac
"$T/hook" post-commit
A
chmod +x "$t/bin/apk"
export PATH=$t/bin FAKE_T=$t UCI_DB=$t/uci PA220_PKG_DIR=$t/etc/pa220 PA220_APK_WORLD=$t/etc/apk/world \
	PA220_PKG_STATE=$t/state PA220_PKG_SLEEP=0 PA220_PKG_NO_SERVICE=1
fail=0
ok() { echo "ok   $1"; }
no() { echo "FAIL $1"; fail=1; }
eq() { [ "$2" = "$3" ] && ok "$1" || { no "$1"; echo "  got:  $(echo "$2" | tr '\n' ' ')"; echo "  want: $(echo "$3" | tr '\n' ' ')"; }; }
P=$t/etc/pa220

# ---- first boot of an image, user installs and removes packages ----
printf 'base-files\nluci\nppp\nuclient-fetch\n' > "$t/etc/apk/world"
pa220-pkgrestore firstboot
eq "firstboot: image world remembered" "$(cat "$P/world.image")" "$(cat "$t/etc/apk/world")"
[ ! -e "$P/pkgrestore.pending" ] && ok "firstboot without a record: nothing queued" || no "firstboot without a record: nothing queued"
apk add tcpdump 'luci-app-ttyd@immortalwrt=1.0-r1' >/dev/null
apk del ppp >/dev/null
eq "hook records adds (tag kept, version pin dropped) and removals" "$(cat "$P/packages.user")" "+luci-app-ttyd@immortalwrt
+tcpdump
-ppp"
apk add ppp >/dev/null
eq "re-adding a default removes the -entry" "$(cat "$P/packages.user")" "+luci-app-ttyd@immortalwrt
+tcpdump"
apk del ppp >/dev/null

# ---- sysupgrade: new root (fresh world), packages.user kept ----
cp "$P/packages.user" "$t/kept"
rm -rf "$P"; mkdir -p "$P"; cp "$t/kept" "$P/packages.user"
printf 'base-files\nluci\nppp\nuclient-fetch\nkmod-hwmon-lm75\n' > "$t/etc/apk/world"
pa220-pkgrestore firstboot
eq "upgrade firstboot: restore queued" "$(cat "$P/pkgrestore.pending")" "$(cat "$t/kept")"
echo tcpdump > "$t/missing"; echo 2 > "$t/offline"; echo 1 > "$t/locked"
: > "$t/apk.calls"
pa220-pkgrestore run >/dev/null
eq "waited for the network (2 empty updates, 1 lock)" "$(grep -c 'apk update' "$t/apk.calls")" 4
grep -qx 'luci-app-ttyd@immortalwrt' "$t/etc/apk/world" && ok "restored the tagged package" || no "restored the tagged package"
grep -qx ppp "$t/etc/apk/world" && no "removed ppp again" || ok "removed ppp again"
eq "missing package -> failed" "$(cat "$P/pkgrestore.failed")" "+tcpdump"
eq "state failed" "$(cat "$t/state")" failed
[ ! -e "$P/pkgrestore.pending" ] && ok "pending consumed" || no "pending consumed"
eq "failed entry stays recorded for the next upgrade" "$(cat "$P/packages.user")" "+luci-app-ttyd@immortalwrt
+tcpdump
-ppp"
apk add htop >/dev/null
grep -qx '+tcpdump' "$P/packages.user" && ok "... also after later apk runs" || no "... also after later apk runs"

# ---- retry once the package exists ----
: > "$t/missing"
pa220-pkgrestore retry >/dev/null
grep -qx tcpdump "$t/etc/apk/world" && ok "retry installs it" || no "retry installs it"
[ ! -e "$P/pkgrestore.failed" ] && ok "retry: failed list gone" || no "retry: failed list gone"
eq "retry: state done" "$(cat "$t/state")" done
eq "record after retry" "$(cat "$P/packages.user")" "+htop
+luci-app-ttyd@immortalwrt
+tcpdump
-ppp"

# ---- no network at all: gives up after the timeout, keeps everything ----
cp "$P/packages.user" "$P/pkgrestore.pending"
uci set pa220.pkgrestore.timeout=0
echo 99 > "$t/offline"
pa220-pkgrestore run >/dev/null
eq "timeout: all moved to failed" "$(cat "$P/pkgrestore.failed")" "$(cat "$P/packages.user")"
pa220-pkgrestore clear >/dev/null
[ ! -e "$P/pkgrestore.failed" ] && ok "clear" || no "clear"
echo 0 > "$t/offline"; uci delete pa220.pkgrestore.timeout

# ---- disabled ----
echo '+foo' > "$P/pkgrestore.pending"; uci set pa220.pkgrestore.enabled=0
pa220-pkgrestore run >/dev/null
[ -s "$P/pkgrestore.pending" ] && ok "disabled: nothing done, still queued" || no "disabled: nothing done, still queued"
uci set pa220.pkgrestore.enabled=1; rm -f "$P/pkgrestore.pending"

# ---- status ----
out=$(pa220-pkgrestore status --tsv)
echo "$out" | grep -q "^user	+tcpdump$" && ok "status --tsv lists the record" || no "status --tsv lists the record"
# without world.image (root from an older firmware): the hook records nothing
rm -f "$P/world.image" "$P/packages.user"
apk add nano >/dev/null
[ ! -e "$P/packages.user" ] && ok "no image record: hook stays quiet" || no "no image record: hook stays quiet"
echo 'installing a b' > "$t/state"
eq "status --tsv: state word and detail" "$(pa220-pkgrestore status --tsv | grep '^state')" "state	installing	a b"
echo 'waiting 30' > "$t/state"
eq "status: readable" "$(pa220-pkgrestore status | head -n 1)" "state: waiting for the package feeds (30s)"
exit $fail

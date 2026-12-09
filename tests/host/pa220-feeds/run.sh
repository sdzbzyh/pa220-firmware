#!/bin/sh
# Host test for openwrt/.../usr/sbin/pa220-feeds (busybox sh, fake uci,
# fake uclient-fetch).
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
B=$repo/openwrt/files/target/linux/octeon/base-files
s=$B/usr/sbin/pa220-feeds
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
bb=$(command -v busybox)
mkdir -p "$t/bin" "$t/share" "$t/repos" "$t/etc/config"
for a in sh awk sed cat grep cmp mv rm mkdir tar gzip find wc touch tr head tail dd printf ls cut; do ln -s "$bb" "$t/bin/$a"; done
cp "$here/fake-uci" "$t/bin/uci"
cp "$B/usr/share/pa220/feeds/ghproxy.list" "$B/usr/share/pa220/feeds/immortalwrt.urls" "$t/share/"
K=https://github.com/sdzbzyh/uboot-qsdk12.5-build/releases/download/pa220-openwrt-r13
printf '# test\n%s-kmods-a/packages.adb\n%s-kmods-b/packages.adb\n%s-kmods-c/packages.adb\n' "$K" "$K" "$K" > "$t/share/kmods.urls"
# fake fetch: direct and ghfast give an index, gh-proxy fails, edgeone gives html
cat > "$t/bin/uclient-fetch" <<'F'
#!/bin/sh
while [ $# -gt 1 ]; do case "$1" in -O) o=$2; shift ;; esac; shift; done
case "$1" in
https://github.com/*|https://ghfast.top/*) printf 'ADBd....index' > "$o" ;;
https://gh-proxy.com/*) exit 4 ;;
*) printf '<html>' > "$o" ;;
esac
F
chmod +x "$t/bin/uclient-fetch"
export PATH=$t/bin UCI_DB=$t/uci PA220_APK_REPOS_D=$t/repos PA220_FEEDS_SHARE=$t/share PA220_KMODS_IMPORT_DIR=$t/srv/pa220-kmods
run() { "$bb" sh "$s" "$@"; }
fail=0
ok() { echo "ok   $1"; }
no() { echo "FAIL $1"; fail=1; }
eq() { [ "$2" = "$3" ] && ok "$1" || { no "$1"; echo "  got:  $2"; echo "  want: $3"; }; }
lines() { grep -v '^#' "$1" 2>/dev/null; }

run apply >/dev/null
eq "direct: kmods list = build URLs" "$(lines "$t/repos/pa220-kmods.list")" "$(grep -v '^#' "$t/share/kmods.urls")"
eq "immortalwrt off by default (commented)" "$(lines "$t/repos/immortalwrt.list")" ""
grep -q '^#@immortalwrt https://downloads.immortalwrt.org/' "$t/repos/immortalwrt.list" && ok "immortalwrt lines present, commented" || no "immortalwrt lines present, commented"

run proxy ghfast >/dev/null
eq "proxy by name -> uci" "$(uci get pa220.feeds.ghproxy)" "https://ghfast.top/"
eq "proxy prefix on github URLs" "$(lines "$t/repos/pa220-kmods.list" | head -n 1)" "https://ghfast.top/$K-kmods-a/packages.adb"
run proxy https://my.proxy.example/gh >/dev/null
eq "custom proxy -> custom" "$(uci get pa220.feeds.ghproxy) $(uci get pa220.feeds.ghproxy_custom)" "custom https://my.proxy.example/gh"
eq "custom proxy gets its slash" "$(lines "$t/repos/pa220-kmods.list" | head -n 1)" "https://my.proxy.example/gh/$K-kmods-a/packages.adb"
run proxy https://gh-proxy.com/ >/dev/null
eq "a listed URL is stored as such" "$(uci get pa220.feeds.ghproxy)" "https://gh-proxy.com/"
uci set pa220.feeds.ghproxy=ftp://bad/
run apply 2>/dev/null >/dev/null
eq "invalid proxy ignored (direct)" "$(lines "$t/repos/pa220-kmods.list" | head -n 1)" "$K-kmods-a/packages.adb"
run proxy off >/dev/null
eq "proxy off" "$(uci get pa220.feeds.ghproxy || echo none)" "none"
run proxy nosuch >/dev/null 2>&1 && no "unknown proxy name refused" || ok "unknown proxy name refused"

run enable immortalwrt >/dev/null
eq "immortalwrt on" "$(lines "$t/repos/immortalwrt.list" | wc -l | tr -d ' ')" 2
lines "$t/repos/immortalwrt.list" | grep -q '^@immortalwrt https://' && ok "tagged @immortalwrt" || no "tagged @immortalwrt"
run disable immortalwrt >/dev/null
eq "immortalwrt off again" "$(lines "$t/repos/immortalwrt.list")" ""

# offline package: pa220-kmods/kmods-{a,b,c}
mkdir -p "$t/pkg/pa220-kmods"
for b in a b c; do mkdir -p "$t/pkg/pa220-kmods/kmods-$b"; printf 'ADBd' > "$t/pkg/pa220-kmods/kmods-$b/packages.adb"; : > "$t/pkg/pa220-kmods/kmods-$b/kmod-x-$b.apk"; done
(cd "$t/pkg" && tar czf ../k.tar.gz pa220-kmods)
run import "$t/k.tar.gz" >/dev/null
eq "import: local feed used" "$(lines "$t/repos/pa220-kmods.list")" "$(for b in a b c; do echo "$t/srv/pa220-kmods/kmods-$b/packages.adb"; done)"
[ -s "$t/srv/pa220-kmods/kmods-b/packages.adb" ] && ok "import: unpacked" || no "import: unpacked"
# r23+ archives carry kmods-d too
mkdir -p "$t/pkg/pa220-kmods/kmods-d"; printf 'ADBd' > "$t/pkg/pa220-kmods/kmods-d/packages.adb"
(cd "$t/pkg" && tar czf ../k4.tar.gz pa220-kmods)
run import "$t/k4.tar.gz" >/dev/null
eq "import: kmods-d used when present" "$(lines "$t/repos/pa220-kmods.list")" "$(for b in a b c d; do echo "$t/srv/pa220-kmods/kmods-$b/packages.adb"; done)"
mkdir -p "$t/bad"; : > "$t/bad/x"; (cd "$t/bad" && tar czf ../bad.tar.gz x)
run import "$t/bad.tar.gz" >/dev/null 2>&1 && no "import refuses a foreign archive" || ok "import refuses a foreign archive"
[ -s "$t/srv/pa220-kmods/kmods-a/packages.adb" ] && ok "... and keeps the old import" || no "... and keeps the old import"
run kmods-local http://192.168.1.10/kmods/ >/dev/null
eq "LAN feed" "$(lines "$t/repos/pa220-kmods.list" | head -n 1)" "http://192.168.1.10/kmods/kmods-a/packages.adb"
run kmods-local off >/dev/null
eq "local off: back to GitHub" "$(lines "$t/repos/pa220-kmods.list" | head -n 1)" "$K-kmods-a/packages.adb"

out=$(run apply)
eq "apply without change: silent, file untouched" "$out" ""

out=$(run test --tsv)
eq "test: direct ok" "$(echo "$out" | awk -F '\t' '$1 == "direct" { print $3 }')" ok
eq "test: ghfast ok" "$(echo "$out" | awk -F '\t' '$1 == "ghfast" { print $3 }')" ok
eq "test: gh-proxy error" "$(echo "$out" | awk -F '\t' '$1 == "gh-proxy" { print $3 }')" error-4
eq "test: html is not an index" "$(echo "$out" | awk -F '\t' '$1 == "edgeone" { print $3 }')" bad-content
run proxy ghfast >/dev/null; run enable immortalwrt >/dev/null
out=$(run show --tsv)
eq "show --tsv: proxy" "$(echo "$out" | awk -F '\t' '$1 == "proxy" { print $2 }')" "https://ghfast.top/"
eq "show --tsv: immortalwrt" "$(echo "$out" | awk -F '\t' '$1 == "immortalwrt" { print $2 }')" 1
eq "show --tsv: kmods_known" "$(echo "$out" | awk -F '\t' '$1 == "kmods_known" { print $2 }')" 3
eq "show --tsv: 3 proxy choices" "$(echo "$out" | grep -c '^choice	')" 3
eq "show --tsv: 5 feed lines" "$(echo "$out" | grep -c '^feed	')" 5
out=$(run test --tsv ghfast)
eq "test NAME: only that one" "$(echo "$out" | cut -f 1,3)" "ghfast	ok"
eq "test custom without custom: nothing" "$(run test --tsv custom)" ""
exit $fail

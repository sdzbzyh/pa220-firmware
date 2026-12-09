#!/bin/bash
#
# Verify a pa220-openwrt-rN release (downloaded into <reldir>) against the
# layer at the commit it was built from. Prints a text report; exit 1 if
# any check fails. Used by the verify jobs in .github/workflows/.
#
#   pa220-openwrt-verify.sh <reldir> <build-commit>
#
set -u
REL=$1 COMMIT=$2
P=openwrt-octeon-generic-pan_pa-220
BF=openwrt/files/target/linux/octeon/base-files
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $*"; }
bad() { fail=$((fail + 1)); echo "FAIL $*"; [ -n "${GITHUB_ACTIONS:-}" ] && echo "::error title=verify::$*"; return 0; }
t() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

echo "# pa220 OpenWrt release check, build commit $COMMIT"
echo "## sha256"
(cd "$REL" && for f in $P-targz-sysupgrade.tar $P-initramfs-kernel.bin $P-targz-rootfs.tar.gz; do
	grep "  $f\$" sha256sums
done > "$W/want" && sha256sum -c "$W/want") && ok "sha256sums match" || bad "sha256sums"

echo "## sysupgrade tar"
tar tf "$REL/$P-targz-sysupgrade.tar" | sed 's/^/  /'
mkdir -p "$W/up" && tar xf "$REL/$P-targz-sysupgrade.tar" -C "$W/up"
D=$(ls -d "$W"/up/sysupgrade-*/ | head -1)
K=$D/kernel
t "board dir sysupgrade-pan_pa-220" test -d "$W/up/sysupgrade-pan_pa-220"
t "kernel is ELF" sh -c "head -c 4 '$K' | od -An -tx1 | grep -q '7f 45 4c 46'"
echo "  kernel: $(stat -c %s "$K") bytes, $(strings -n 12 "$K" | grep -m1 '^Linux version' | cut -c1-100)"
cl=$(strings -n 8 "$K" | grep -m1 'CMDLINE:-root=/dev/mmcblk0p')
echo "  built-in command line: $cl"
case "$cl" in "CMDLINE:-root=/dev/mmcblk0p3 "*) ok "kernel root=/dev/mmcblk0p3 (default, patched at install)" ;; *) bad "kernel cmdline '$cl'" ;; esac
t "root is gzip (targz)" sh -c "head -c 2 '$D/root' | od -An -tx1 | grep -q '1f 8b'"
if strings -n 6 "$K" | grep -q 'u-boot-env'; then ok "DTB: u-boot-env partition"; else bad "DTB: no u-boot-env"; fi
if strings -n 6 "$K" | grep -q 'u-boot-env2'; then ok "DTB: u-boot-env2 partition"; else bad "DTB: no u-boot-env2"; fi
mkdir -p "$W/root" && tar xzf "$D/root" -C "$W/root" 2>/dev/null
R=$W/root

echo "## layer files == build commit $COMMIT"
for f in lib/functions/pa220.sh usr/sbin/pa220-install usr/sbin/pa220-boot www/luci-static/resources/view/pa220/boot.js; do
	if git show "$COMMIT:$BF/$f" 2>/dev/null | cmp -s - "$R/$f"; then ok "$f identical"; else bad "$f differs or missing"; fi
done
for f in usr/sbin/pa220-install usr/sbin/pa220-boot usr/sbin/pa220-install-p3; do t "$f executable" test -x "$R/$f"; done
t "etc/pa220-build" test -s "$R/etc/pa220-build"
sed 's/^/  /' "$R/etc/pa220-build" 2>/dev/null

echo "## patches 1001-1004 in the image"
t "05_compat-version: inroot -> 3.0" grep -q '3.0' "$R/etc/board.d/05_compat-version"
t "99-pa220-boot-mount: split only" grep -q 'pa220_layout)" = split' "$R/etc/uci-defaults/99-pa220-boot-mount"
t "platform.sh sources pa220.sh" grep -q 'functions/pa220.sh' "$R/lib/upgrade/platform.sh"
t "uboot-envtools octeon: u-boot-env" grep -rq 'u-boot-env' "$R/etc/uci-defaults/"
t "LuCI menu entry" sh -c "grep -rlq 'pa220/boot' '$R/usr/share/luci/menu.d/'"
t "LuCI ACL" sh -c "grep -rlq 'pa220-boot' '$R/usr/share/rpcd/acl.d/'"

echo "## tools the scripts use"
for c in fw_printenv fw_setenv mkfs.ext4 sfdisk; do
	if [ -e "$R/usr/sbin/$c" ] || [ -e "$R/usr/bin/$c" ] || [ -e "$R/sbin/$c" ] || [ -L "$R/usr/sbin/$c" ]; then ok "$c"; else bad "$c missing"; fi
done
bb=$R/bin/busybox
for a in strings sha256sum hexdump tar dd awk; do
	if strings -n 2 "$bb" | grep -qx "$a"; then ok "busybox applet $a"; else bad "busybox applet $a"; fi
done

if git show "$COMMIT:openwrt/i18n/pa220.zh-cn.po" >/dev/null 2>&1; then
echo "## O2/O3 (hardware, Chinese, feeds)"
for f in usr/sbin/pa220-sensors usr/sbin/pa220-feeds sbin/init_kf \
	etc/uci-defaults/90-pa220-feeds etc/uci-defaults/91-pa220-luci-zh \
	etc/apk/keys/immortalwrt-25.12.pem \
	usr/share/luci/menu.d/luci-pa220-sensors.json usr/share/rpcd/acl.d/luci-app-pa220-sensors.json \
	www/luci-static/resources/view/pa220/sensors.js; do
	if git show "$COMMIT:$BF/$f" 2>/dev/null | cmp -s - "$R/$f"; then ok "$f identical"; else bad "$f differs or missing"; fi
done
for f in usr/sbin/pa220-sensors usr/sbin/pa220-feeds sbin/init_kf; do t "$f executable" test -x "$R/$f"; done
# r12 shipped a static immortalwrt.list; from r14 pa220-feeds writes it at boot
if git show "$COMMIT:$BF/etc/apk/repositories.d/immortalwrt.list" >/dev/null 2>&1; then
	f=etc/apk/repositories.d/immortalwrt.list
	if git show "$COMMIT:$BF/$f" | cmp -s - "$R/$f"; then ok "$f identical"; else bad "$f differs or missing"; fi
fi
git show "$COMMIT:openwrt/i18n/pa220.zh-cn.po" > "$W/zh.po"
python3 openwrt/i18n/po2lmo.py "$W/zh.po" "$W/zh.lmo" >/dev/null
t "pa220.zh-cn.lmo == po2lmo(pa220.zh-cn.po)" cmp -s "$W/zh.lmo" "$R/usr/lib/lua/luci/i18n/pa220.zh-cn.lmo"
t "LuCI base zh-cn catalog" sh -c "ls '$R'/usr/lib/lua/luci/i18n/base.zh-cn.lmo"
n=$(ls "$R"/usr/lib/lua/luci/i18n/ 2>/dev/null | grep -c 'zh-cn.lmo$')
echo "  zh-cn catalogs in the image: $n"
[ "$n" -ge 5 ] && ok "zh-cn catalogs >= 5" || bad "only $n zh-cn catalogs"
t "temperatures.js translates labels (1006)" grep -q '_(t.label)' "$R/www/luci-static/resources/view/pa220/temperatures.js"
t "max1363.ko in the image" sh -c "find '$R/lib/modules' -name max1363.ko | grep -q ."
t "i2cget" sh -c "test -e '$R/usr/sbin/i2cget' || test -e '$R/usr/bin/i2cget'"
t "devmem applet" sh -c "strings -n 2 '$R/bin/busybox' | grep -qx devmem"
if strings -n 6 "$K" | grep -q 'maxim,max1139'; then ok "DTB: maxim,max1139"; else bad "DTB: no max1139"; fi
if strings -n 6 "$K" | grep -q 'lock found on all lanes of QSGMII link'; then ok "kernel: 963 QSGMII lane lock"; else bad "kernel: no 963 code"; fi
if strings -n 6 "$K" | grep -q 'm1680_errata'; then ok "kernel: 963 m1680_errata"; else bad "kernel: no m1680_errata"; fi
t "image key /etc/apk/keys/public-key.pem" test -s "$R/etc/apk/keys/public-key.pem"
kl=$R/etc/apk/repositories.d/pa220-kmods.list
sed 's/^/  /' "$kl" 2>/dev/null
sed 's/^/  distfeeds: /' "$R/etc/apk/repositories.d/distfeeds.list" 2>/dev/null
for u in $(grep '^https://' "$kl" 2>/dev/null); do
	c=$(curl -sL -o "$W/ndx" -w '%{http_code}' "$u")
	[ "$c" = 200 ] && [ -s "$W/ndx" ] && ok "feed reachable: ${u#https://github.com/}" || bad "feed $u -> $c"
done
if git show "$COMMIT:openwrt/ci/kmods-feed.sh" 2>/dev/null | grep -q 'kmods-d'; then nfeeds=4; else nfeeds=3; fi
[ "$(grep -c '^https://' "$kl" 2>/dev/null)" = $nfeeds ] && ok "pa220-kmods.list: $nfeeds feeds" || bad "pa220-kmods.list feeds (want $nfeeds)"
b=$(grep -m1 'kmods-b/packages.adb' "$kl" 2>/dev/null); b=${b%/packages.adb}
repo=${GITHUB_REPOSITORY:-sdzbzyh/pa220-firmware}
rid=$(gh api "repos/$repo/releases/tags/${b##*/}" --jq .id 2>/dev/null)
f=$(gh api --paginate "repos/$repo/releases/$rid/assets?per_page=100" --jq '.[].name' 2>/dev/null | grep -m1 '^kmod-nft-bridge-')
if [ -n "$f" ] && [ "$(curl -sL -o /dev/null -w '%{http_code}' "$b/$f")" = 200 ]; then ok "kmod download: $f"; else bad "kmod download kmod-nft-bridge ($f)"; fi
fi

if git show "$COMMIT:$BF/usr/sbin/pa220-pkgrestore" >/dev/null 2>&1; then
echo "## r14 (feeds, proxy, package restore, compat, LM75, uclient, no eMMC automount)"
for f in usr/sbin/pa220-pkgrestore usr/sbin/pa220-sensors \
	etc/init.d/pa220-feeds etc/init.d/pa220-compat etc/init.d/pa220-pkgrestore \
	etc/apk/commit_hooks.d/pa220-packages.sh lib/upgrade/keep.d/pa220-packages \
	etc/uci-defaults/92-pa220-packages usr/share/pa220/feeds/ghproxy.list usr/share/pa220/feeds/immortalwrt.urls \
	usr/share/luci/menu.d/luci-pa220-feeds.json usr/share/rpcd/acl.d/luci-app-pa220-feeds.json \
	www/luci-static/resources/view/pa220/feeds.js \
	etc/hotplug.d/block/20-pa220-usb-mount etc/uci-defaults/93-pa220-emmc-nomount; do
	git cat-file -e "$COMMIT:$BF/$f" 2>/dev/null || { echo "  (not in this layer, moved in r23: $f)"; continue; }
	if git show "$COMMIT:$BF/$f" 2>/dev/null | cmp -s - "$R/$f"; then ok "$f identical"; else bad "$f differs or missing"; fi
done
for f in usr/sbin/pa220-pkgrestore etc/init.d/pa220-feeds etc/init.d/pa220-compat etc/init.d/pa220-pkgrestore \
	etc/apk/commit_hooks.d/pa220-packages.sh etc/uci-defaults/92-pa220-packages etc/uci-defaults/93-pa220-emmc-nomount; do t "$f executable" test -x "$R/$f"; done
for l in S12pa220-compat S15pa220-feeds S99pa220-pkgrestore; do t "init enabled: $l" test -L "$R/etc/rc.d/$l"; done
t "USB automount without anon_mount (1010: PAN-OS partitions not mounted)" sh -c "! grep -q 'set fstab' '$R/etc/uci-defaults/99-pa220-usb-automount'"
t "fstab default: anon_mount 0" sh -c "! grep -q \"anon_mount.*'1'\" '$R/etc/config/fstab' 2>/dev/null"
t "no static immortalwrt.list (generated at boot)" test ! -e "$R/etc/apk/repositories.d/immortalwrt.list"
ku=$R/usr/share/pa220/feeds/kmods.urls
nk=$(grep -c '^https://github.com/' "$ku" 2>/dev/null)
if git show "$COMMIT:openwrt/ci/kmods-feed.sh" 2>/dev/null | grep -q 'kmods-d'; then want=4; else want=3; fi
[ "$nk" = $want ] && ok "kmods.urls: $want GitHub feeds" || bad "kmods.urls: $nk feeds (want $want)"
t "initial pa220-kmods.list == kmods.urls" bash -c "diff <(grep -v '^#' '$ku') <(grep -v '^#' '$kl')"
t "lm75.ko in the image" sh -c "find '$R/lib/modules' -name lm75.ko | grep -q ."
if strings -n 6 "$K" | grep -q 'national,lm75'; then ok "DTB: national,lm75 (1008)"; else bad "DTB: no lm75"; fi
t "pa220-temps: LM75 labels (1009)" grep -q 'Board sensor 0x48 (LM75)' "$R/usr/libexec/pa220-temps"
t "temperatures.js: one title (1009)" grep -q "new form.Map('pa220', '', '')" "$R/www/luci-static/resources/view/pa220/temperatures.js"
uv=$(awk '/^P:libuclient/ { f = 1 } f && /^V:/ { print substr($0, 3); exit }' "$R/lib/apk/db/installed" 2>/dev/null)
echo "  libuclient $uv"
case "$uv" in *-r11) ok "libuclient release 11 (long header lines, 1007)" ;; *) bad "libuclient '$uv' (want -r11)" ;; esac
fi

if git show "$COMMIT:$BF/usr/sbin/pa220-octeon" >/dev/null 2>&1; then
echo "## r15 (time zone, jack LED default, CN7130 units, power throttle)"
for f in usr/sbin/pa220-tz usr/sbin/pa220-octeon etc/init.d/pa220-tz etc/uci-defaults/94-pa220-tz \
	etc/uci-defaults/99-pa220-leds-default www/luci-static/resources/view/pa220/tz.js; do
	git cat-file -e "$COMMIT:$BF/$f" 2>/dev/null || { echo "  (not in this layer, moved in r23: $f)"; continue; }
	if git show "$COMMIT:$BF/$f" 2>/dev/null | cmp -s - "$R/$f"; then ok "$f identical"; else bad "$f differs or missing"; fi
done
for f in usr/sbin/pa220-tz usr/sbin/pa220-octeon etc/init.d/pa220-tz; do t "$f executable" test -x "$R/$f"; done
t "init enabled: pa220-tz" sh -c "ls '$R/etc/rc.d/' | grep -q 'pa220-tz'"
if strings -n 6 "$K" | grep -q 'octeon_power_throttle'; then ok "kernel: octeon_power_throttle (965)"; else bad "kernel: no power throttle (965)"; fi
t "devmem in busybox (pa220-octeon, pa220-sensors)" test -e "$R/sbin/devmem" -o -e "$R/bin/devmem" -o -e "$R/usr/sbin/devmem" -o -e "$R/usr/bin/devmem"
fi

if git show "$COMMIT:$BF/usr/sbin/pa220-check" >/dev/null 2>&1; then
echo "## r15+ (flow offload, ethtool -S, hardware crypto, thermal, pa220-check)"
for f in usr/sbin/pa220-check usr/sbin/pa220-crypto usr/sbin/pa220-thermal etc/init.d/pa220-thermal \
	etc/uci-defaults/95-pa220-thermal etc/uci-defaults/99-pa220-flow-offload-hw; do
	if git show "$COMMIT:$BF/$f" 2>/dev/null | cmp -s - "$R/$f"; then ok "$f identical"; else bad "$f differs or missing"; fi
	t "$f executable" test -x "$R/$f"
done
t "init enabled: pa220-thermal" sh -c "ls '$R/etc/rc.d/' | grep -q 'pa220-thermal'"
if strings -n 6 "$K" | grep -q 'octeon_ethernet.flow_stats'; then ok "kernel: flow offload (966)"; else bad "kernel: no octeon_ethernet.flow_stats (966)"; fi
if strings -n 6 "$K" | grep -qx 'rx_ipd_dropped_packets'; then ok "kernel: ethtool -S counters (967)"; else bad "kernel: no ethtool stats (967)"; fi
for m in octeon-md5 octeon-sha1 octeon-sha256 octeon-sha512 cryptodev; do
	t "$m.ko in the image (COP2 hash / cryptodev)" sh -c "find '$R/lib/modules' -name '$m.ko' | grep -q ."
done
t "openssl devcrypto engine" sh -c "ls '$R'/usr/lib/engines-*/devcrypto.so"
t "devcrypto.cnf" test -f "$R/etc/ssl/modules.cnf.d/devcrypto.cnf"
t "ethtool" test -x "$R/usr/sbin/ethtool"
t "openssl binary" test -x "$R/usr/bin/openssl"
t "firewall4: per-device offload fallback (fw4 100)" grep -q 'let capable = filter(devices' "$R/usr/share/ucode/fw4.uc"
t "LuCI: flow offload status (1012)" grep -q 'flow_offloading_hw' "$R/www/luci-static/resources/view/pa220/network.js"
fi

if git show "$COMMIT:$BF/www/luci-static/resources/pa220/tz.js" >/dev/null 2>&1; then
echo "## r23 (LuCI moves, kmods-d, port link interrupt 968, crypto engine default, thermal %)"
for f in www/luci-static/resources/pa220/tz.js www/luci-static/resources/pa220/feeds.js \
	usr/share/rpcd/acl.d/luci-app-pa220-tz.json usr/share/rpcd/acl.d/luci-app-pa220-feeds.json \
	etc/uci-defaults/96-pa220-crypto-engine; do
	if git show "$COMMIT:$BF/$f" 2>/dev/null | cmp -s - "$R/$f"; then ok "$f identical"; else bad "$f differs or missing"; fi
done
t "96-pa220-crypto-engine executable" test -x "$R/etc/uci-defaults/96-pa220-crypto-engine"
for f in usr/share/luci/menu.d/luci-pa220-tz.json usr/share/luci/menu.d/luci-pa220-feeds.json \
	www/luci-static/resources/view/pa220/tz.js www/luci-static/resources/view/pa220/feeds.js; do
	t "no $f (moved)" test ! -e "$R/$f"
done
sj=$R/www/luci-static/resources/view/system/system.js
pj=$R/www/luci-static/resources/view/package-manager.js
t "System -> System: time zone tab (luci-patches/0001)" sh -c "grep -q 'pa220tz' '$sj' && grep -q 'pa220.tz' '$sj'"
t "System -> Software: feeds button (luci-patches/0002)" grep -q 'pa220.feeds' "$pj"
t "pa220-crypto: engine on by default" grep -q 'engine on .*(default)' "$R/usr/sbin/pa220-crypto"
t "pa220-thermal: levels in % of the factory default" grep -q 'cat "$d/default") \* pct / 100' "$R/usr/sbin/pa220-thermal"
if strings -n 6 "$K" | grep -q 'port link interrupt on GPIO %d'; then ok "kernel: port link interrupt (968)"; else bad "kernel: no 968 code"; fi
if strings -n 6 "$K" | grep -q 'link_irq_state'; then ok "kernel: pa220.link_irq_state (968)"; else bad "kernel: no link_irq_state"; fi
repo=${repo:-${GITHUB_REPOSITORY:-sdzbzyh/pa220-firmware}}
d=$(grep -m1 'kmods-d/packages.adb' "$kl" 2>/dev/null); d=${d%/packages.adb}
rid=$(gh api "repos/$repo/releases/tags/${d##*/}" --jq .id 2>/dev/null)
gh api --paginate "repos/$repo/releases/$rid/assets?per_page=100" --jq '.[].name' 2>/dev/null > "$W/kd"
echo "  ${d##*/}: $(grep -c '\.apk$' "$W/kd") packages"
t "kmods-d: packages.adb" grep -qx packages.adb "$W/kd"
t "kmods-d: no ~ or : in asset names" sh -c "! grep -q '[~:]' '$W/kd'"
f=$(grep -m1 '\.apk$' "$W/kd")
if [ -z "$f" ]; then bad "kmods-d has no packages (expected the ~ versions: mt76, ath10k-ct, ...)"
elif [ "$(curl -sL -o /dev/null -w '%{http_code}' "$d/$f")" = 200 ]; then ok "kmods-d download: $f"; else bad "kmods-d download $f"; fi
tag=${d##*/}; tag=${tag%-kmods-d}
rec=records/builds/${tag#pa220-openwrt-}.txt
if [ -f "$rec" ]; then
	grep 'kmods-d' "$rec" | sed 's/^/  /'
	t "kmods-d: apk fetches \${name}-\${hash}.apk through the index (build record)" grep -q 'kmods-d fetch test: ok' "$rec"
fi
rid=$(gh api "repos/$repo/releases/tags/$tag" --jq .id 2>/dev/null)
t "offline package $tag-kmods.tar.gz" sh -c "gh api --paginate 'repos/$repo/releases/$rid/assets?per_page=100' --jq '.[].name' | grep -qx '$tag-kmods.tar.gz'"
fi

echo "## initramfs"
I=$REL/$P-initramfs-kernel.bin
t "initramfs kernel is ELF" sh -c "head -c 4 '$I' | od -An -tx1 | grep -q '7f 45 4c 46'"
echo "  $(stat -c %s "$I") bytes, $(strings -n 12 "$I" | grep -m1 '^Linux version' | cut -c1-100)"

echo
echo "verify: $pass passed, $fail failed"
[ $fail = 0 ]

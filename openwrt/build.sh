#!/bin/sh
#
# Assemble the sdzbzyh PA-220 OpenWrt build tree:
#   author's pa220-openwrt (pinned) + this repository's openwrt/ layer
#   -> author's setup.sh (clones OpenWrt v25.12.6, applies everything,
#      installs the feeds, writes .config)
#
#   openwrt/build.sh <work-dir> [--no-setup]
#
# Then:  cd <work-dir>/openwrt && make download && make -j$(nproc)
#
# Layer (openwrt/ in this repository):
#   files/            copied over the author's openwrt/ folder (same paths
#                     as in the OpenWrt tree); new files and replacements
#   patches/1*.patch  added to the author's patches/ (applied after his
#                     000x patches, to the files as he left them)
#   pa220.diffconfig.append   appended to the author's pa220.diffconfig
#   luci-patches/*.patch      LuCI's own pages (-p1 in feeds/luci, the
#                     commit OpenWrt's feeds.conf.default pins), applied
#                     after setup.sh has installed the feeds
#   ../scripts/pa220-install-p3  -> /usr/sbin/pa220-install-p3 in the image
#
# --no-setup: stop after assembling <work-dir>/src (CI dry run, no clone
# of OpenWrt, no feeds).
#
set -e
export LC_ALL=C

AUTHOR_URL=https://github.com/sdzbzyh/pa220-openwrt.git
AUTHOR_REV=801717ba6a8a59ed2cfd53bf3e1b19841fecd2e8

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)
work=${1:?usage: openwrt/build.sh <work-dir> [--no-setup]}
mkdir -p "$work"
work=$(cd "$work" && pwd)

if [ ! -d "$work/author/.git" ]; then
	git clone -q "$AUTHOR_URL" "$work/author"
fi
git -C "$work/author" fetch -q origin "$AUTHOR_REV" 2>/dev/null || true
git -C "$work/author" checkout -q "$AUTHOR_REV"

rm -rf "$work/src"
cp -a "$work/author/openwrt" "$work/src"
cp -a "$here/files/." "$work/src/"
install -m 755 "$repo/scripts/pa220-install-p3" \
	"$work/src/target/linux/octeon/base-files/usr/sbin/pa220-install-p3"
for p in "$here"/patches/*.patch; do
	cp "$p" "$work/src/patches/"
done
cat "$here/pa220.diffconfig.append" >> "$work/src/pa220.diffconfig"

# Chinese for the PA-220 LuCI pages (author's and ours): LuCI loads every
# /usr/lib/lua/luci/i18n/*.zh-cn.lmo
i18n="$work/src/target/linux/octeon/base-files/usr/lib/lua/luci/i18n"
mkdir -p "$i18n"
python3 "$here/i18n/po2lmo.py" "$here/i18n/pa220.zh-cn.po" "$i18n/pa220.zh-cn.lmo"

# Kernel module feed of this build (CI: GitHub releases <base>-kmods-a/b/c/d,
# see .github/workflows/pa220-openwrt.yml). Without PA220_KMODS_URL_BASE
# (local build) the list only explains where the modules would come from.
# The URLs go to /usr/share/pa220/feeds/kmods.urls; pa220-feeds writes the
# apk list from them (GitHub proxy / local directory per /etc/config/pa220).
# The list written here is what the image starts with (= no proxy).
ku="$work/src/target/linux/octeon/base-files/usr/share/pa220/feeds/kmods.urls"
kl="$work/src/target/linux/octeon/base-files/etc/apk/repositories.d/pa220-kmods.list"
mkdir -p "$(dirname "$ku")" "$(dirname "$kl")"
{
	echo "# pa220 kmods feed of this build (kmods-a/b/c/d), see pa220-feeds"
	if [ -n "$PA220_KMODS_URL_BASE" ]; then
		for b in a b c d; do
			echo "$PA220_KMODS_URL_BASE-kmods-$b/packages.adb"
		done
	fi
} > "$ku"
{
	echo "# Kernel modules built together with this firmware; only these fit"
	echo "# its kernel. Signed with this build's key (/etc/apk/keys/public-key.pem)."
	echo "# Rewritten by pa220-feeds from /etc/config/pa220 (proxy, local feed)."
	if [ -n "$PA220_KMODS_URL_BASE" ]; then
		grep -v '^#' "$ku"
	else
		echo "# local build: no published kmod feed; use bin/targets/octeon/generic/packages"
	fi
} > "$kl"

# version stamp shown by the image (/etc/pa220-build)
mkdir -p "$work/src/target/linux/octeon/base-files/etc"
{
	echo "sdzbzyh PA-220 OpenWrt"
	echo "layer: $(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo unknown)"
	echo "author: ${AUTHOR_REV%"${AUTHOR_REV#????????}"}"
} > "$work/src/target/linux/octeon/base-files/etc/pa220-build"

echo "assembled: $work/src"
[ "$2" = --no-setup ] && exit 0

sh "$work/src/setup.sh" "$work/openwrt"

# LuCI is a feed, not part of the OpenWrt tree setup.sh patches: our changes
# to LuCI's pages go into feeds/luci (package/feeds/luci links there). A
# patch that does not apply stops the build; a second run sees it applied.
luci="$work/openwrt/feeds/luci"
for p in "$here"/luci-patches/*.patch; do
	[ -f "$p" ] || continue
	if patch -d "$luci" -p1 -R -f -s --dry-run < "$p" >/dev/null 2>&1; then
		echo "luci: ${p##*/} already applied"
	else
		patch -d "$luci" -p1 -f -s --no-backup-if-mismatch < "$p"
		echo "luci: ${p##*/} applied"
	fi
done

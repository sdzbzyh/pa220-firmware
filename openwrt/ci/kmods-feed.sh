#!/bin/sh
#
# Build the kernel module feed of one firmware build (sdzbzyh PA-220).
#
#   openwrt/ci/kmods-feed.sh <openwrt-tree> <out-dir>
#
# Every kmod-*.apk the build produced (CONFIG_ALL_KMODS) goes into one of
# three fixed buckets, <out-dir>/kmods-a (kmod-a* .. kmod-f*), kmods-b
# (g .. o) and kmods-c (p .. z, digits), each with its own packages.adb,
# signed with the build key (private-key.pem in the tree; the image has the
# public half in /etc/apk/keys). The image's pa220-kmods.list names exactly
# these three feeds (openwrt/build.sh), so the buckets are fixed; a GitHub
# release holds at most 1000 assets, hence three.
# GitHub turns '~' and ':' in asset names into '.', which would break the
# file names apk asks for (name-version.apk; versions like
# 2026.03.19~39c960c3-r3: mt76, ath10k-ct, rtl8812au-ct, nat46, mtd-rw).
# Those go into a fourth feed, kmods-d, whose index tells apk to fetch
# ${name}-${hash}.apk instead (apk 3 --pkgname-spec; ${hash} is the
# package's identity hash from the index), and the files are renamed to
# that. Its fetch is tested here with the build's own apk.
#
set -e
t=${1:?openwrt tree}
out=${2:?out dir}
apk=$t/staging_dir/host/bin/apk
key=$t/private-key.pem
[ -x "$apk" ] || { echo "no $apk" >&2; exit 1; }
[ -s "$key" ] || { echo "no $key" >&2; exit 1; }

rm -rf "$out"
mkdir -p "$out/kmods-a" "$out/kmods-b" "$out/kmods-c" "$out/kmods-d"

find "$t/bin" -name 'kmod-*.apk' | sort | while read -r f; do
	n=${f##*/}
	case "$n" in
	*'~'*|*:*) [ -e "$out/kmods-d/$n" ] || cp "$f" "$out/kmods-d/"; continue ;;
	esac
	c=${n#kmod-}
	case "$c" in
	[a-f]*) b=a ;;
	[g-o]*) b=b ;;
	*) b=c ;;
	esac
	[ -e "$out/kmods-$b/$n" ] || cp "$f" "$out/kmods-$b/"
done

for b in a b c; do
	d=$out/kmods-$b
	if ! ls "$d"/*.apk >/dev/null 2>&1; then
		echo "kmods-$b: empty" >&2
		exit 1
	fi
	(cd "$d" && "$apk" mkndx --root "$t" --keys-dir "$t" --allow-untrusted \
		--sign "$key" --output packages.adb ./*.apk)
	n=$(ls "$d"/*.apk | wc -l)
	echo "kmods-$b: $n packages"
	if [ "$n" -gt 990 ]; then
		echo "kmods-$b has $n packages, more than a GitHub release takes" >&2
		exit 1
	fi
done

# kmods-d: index with a name spec, then rename the files to it. Nothing
# here may stop the a/b/c feeds from being published.
set +e
d=$out/kmods-d
spec='${name}-${hash}.apk'
if ls "$d"/*.apk >/dev/null 2>&1; then
	if (cd "$d" && "$apk" mkndx --root "$t" --keys-dir "$t" --allow-untrusted \
		--pkgname-spec "$spec" --sign "$key" --output packages.adb ./*.apk); then
		# name, version, identity hash (hex, = ${hash}) of every package
		"$apk" --keys-dir "$t" --allow-untrusted adbdump "$d/packages.adb" | awk '
			/^[ \t]*- name: / { sub(/^[ \t]*- name: /, ""); gsub(/^\047|\047$/, ""); n = $0; v = ""; next }
			/^[ \t]*version: / && n != "" { sub(/^[ \t]*version: /, ""); gsub(/^\047|\047$/, ""); v = $0; next }
			/^[ \t]*arch: / && a == "" { sub(/^[ \t]*arch: /, ""); a = $0 }
			/^[ \t]*hashes: / && n != "" { sub(/^[ \t]*hashes: /, ""); print n "\t" v "\t" $0; n = "" }
			END { if (a != "") print "#arch\t" a }' > "$out/kmods-d.map"
		arch=$(awk -F'\t' '$1 == "#arch" { print $2 }' "$out/kmods-d.map")
		nren=0
		while IFS='	' read -r pn pv ph; do
			case "$pn" in '#'*|'') continue ;; esac
			if [ -f "$d/$pn-$pv.apk" ] && [ -n "$ph" ]; then
				mv "$d/$pn-$pv.apk" "$d/$pn-$ph.apk" && nren=$((nren + 1))
			else
				echo "kmods-d: no file for $pn $pv" >&2
			fi
		done < "$out/kmods-d.map"
		rm -f "$out/kmods-d.map"
		# a file the index does not name would be fetched by nobody
		for f in "$d"/*.apk; do
			case "${f##*/}" in *'~'*|*:*) echo "kmods-d: ${f##*/} not renamed, left out" >&2; rm -f "$f" ;; esac
		done
		echo "kmods-d: $nren packages (~ or : in the version; files named \${name}-\${hash}.apk)"
		ls "$d" | sed 's/^/  /'
		# does apk ask for exactly these names?
		one=$(ls "$d"/*.apk 2>/dev/null | head -1); one=${one##*/}; one=${one%-*}
		r=$(mktemp -d)
		if [ -n "$one" ] && "$apk" --root "$r" ${arch:+--arch "$arch"} --keys-dir "$t" --allow-untrusted \
			--no-cache --repository "$d/packages.adb" fetch -o "$r" "$one" > "$r/log" 2>&1 &&
			ls "$r"/*.apk >/dev/null 2>&1; then
			echo "kmods-d fetch test: ok ($one -> $(cd "$r" && ls *.apk))"
		else
			echo "kmods-d fetch test: FAILED ($one): $(head -5 "$r/log" | tr '\n' ' ')"
		fi
		rm -rf "$r"
	else
		echo "kmods-d: mkndx failed, feed left empty" >&2
		rm -f "$d"/*.apk "$d/packages.adb"
	fi
fi
if [ ! -s "$d/packages.adb" ]; then
	echo "kmods-d: empty"
	(cd "$d" && "$apk" mkndx --root "$t" --keys-dir "$t" --allow-untrusted \
		--sign "$key" --output packages.adb)
fi
for b in a b c d; do
	if ls "$out/kmods-$b" | grep -q '[~:]'; then
		echo "kmods-$b: file name with ~ or : (GitHub would rename it)" >&2
	fi
done
exit 0

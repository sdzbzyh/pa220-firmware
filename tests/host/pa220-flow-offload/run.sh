#!/bin/sh
# Host test for the routing/NAT fast path frame code (kernel patch 966,
# drivers/staging/octeon/ethernet-flow-pkt.h): taken out of the patch,
# compiled for the host, and also in a big-endian build when the
# compiler can target one (the OCTEON is big-endian), run under qemu if
# available.
set -e
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
p=$(ls "$repo"/openwrt/files/target/linux/octeon/patches-6.12/966-*.patch)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT

# the new file in the patch: lines of its "@@ -0,0" hunk without the '+'
awk '
	/^\+\+\+ b\/drivers\/staging\/octeon\/ethernet-flow-pkt.h$/ { f = 1; next }
	f && /^@@/ { next }
	f && /^\+/ { print substr($0, 2); next }
	f { exit }
' "$p" > "$t/ethernet-flow-pkt.h"
[ -s "$t/ethernet-flow-pkt.h" ] || { echo "FAIL ethernet-flow-pkt.h not found in $p"; exit 1; }

cc=${CC:-cc}
$cc -O2 -Wall -Wextra -Wno-unused-function -Werror -I"$t" -o "$t/test" "$here/test.c"
"$t/test"

# big-endian: the OCTEON byte order
if command -v qemu-mips64 >/dev/null 2>&1 &&
   command -v mips64-linux-gnuabi64-gcc >/dev/null 2>&1; then
	mips64-linux-gnuabi64-gcc -static -O2 -I"$t" -o "$t/test-be" "$here/test.c"
	qemu-mips64 "$t/test-be"
else
	echo "skip big-endian run (no mips64 cross compiler / qemu-mips64)"
fi

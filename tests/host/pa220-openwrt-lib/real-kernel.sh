#!/bin/sh
# real-kernel.sh <pa220.sh> <kernel.elf> <expected offset>
# CI: lib/functions/pa220.sh on a released kernel (root=/dev/mmcblk0p2).
lib=$1 k=$2 off=$3
. "$lib"
r=$(pa220_kernel_root "$k") || { echo "FAIL: no command line found"; exit 1; }
echo "lib: $r"
[ "$r" = "$off 2" ] || { echo "FAIL: expected '$off 2'"; exit 1; }
pa220_kernel_set_root "$k" 3 || { echo "FAIL: set_root 3"; exit 1; }
[ "$(pa220_kernel_root "$k")" = "$off 3" ] || { echo "FAIL: not p3 after patch"; exit 1; }
pa220_kernel_set_root "$k" 3 || { echo "FAIL: idempotent set_root"; exit 1; }
echo "LIB OK"

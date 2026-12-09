#!/bin/sh
# sdzbzyh PA-220: keep /etc/pa220/packages.user up to date (restored after a
# system upgrade by pa220-pkgrestore). Never fails an apk run.
[ "$1" = post-commit ] || exit 0
[ -x /usr/sbin/pa220-pkgrestore ] && /usr/sbin/pa220-pkgrestore record >/dev/null 2>&1
exit 0

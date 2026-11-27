#!/bin/sh
# Pins the Alpine packages the build installs. Installs ALPINE_PACKAGES, and
# BUILD_PACKAGES, each on its own copy of the minirootfs after `apk upgrade`,
# and writes every package that ends up installed, with its SHA-256, to
# build/apk-rootfs.lock and build/apk-build.lock. The build container starts
# from the same minirootfs. Run it on Alpine to take Alpine's updates.
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

fetch_minirootfs

# lock NAME PACKAGE...: writes build/apk-NAME.lock.
lock() {
	name=$1
	shift
	r=$WORK/lock-$name
	rm -rf "$r" "$r.apk"
	mkdir -p "$r" "$r.apk"
	tar -xzpf "$MINIROOTFS" -C "$r"
	printf '%s\n' "$ALPINE_URL/main" "$ALPINE_URL/community" > "$r/etc/apk/repositories"
	cp /etc/resolv.conf "$r/etc/resolv.conf"
	apk --root "$r" --no-cache --quiet upgrade
	apk --root "$r" --no-cache --quiet add "$@"

	awk -F: '/^P:/ { print $2 }' "$r/lib/apk/db/installed" > "$r.names"
	awk -F: '/^P:/ { p = $2 } /^V:/ { print p "-" $2 ".apk" }' "$r/lib/apk/db/installed" |
		LC_ALL=C sort > "$r.want"
	# apk fetch takes names, not versions, so this checks that it fetched
	# what was installed.
	# shellcheck disable=SC2046 # one argument per package
	apk --root "$r" --no-cache fetch --url -o "$r.apk" $(cat "$r.names") > "$r.urls"
	(cd "$r.apk" && ls) | LC_ALL=C sort | cmp -s - "$r.want" ||
		die "Alpine's repository changed while locking; run lock-apk.sh again"

	while read -r url; do
		printf '%s  %s\n' "$(sha256sum "$r.apk/${url##*/}" | cut -d' ' -f1)" "${url#"$ALPINE_URL/"}"
	done < "$r.urls" | LC_ALL=C sort -k2 > "$ROOT/build/apk-$name.lock"
	log "pinned $(wc -l < "$ROOT/build/apk-$name.lock") packages in build/apk-$name.lock"
	rm -rf "$r" "$r.apk" "$r.names" "$r.want" "$r.urls"
}

# shellcheck disable=SC2086 # one argument per package
lock rootfs $ALPINE_PACKAGES
# shellcheck disable=SC2086
lock build $BUILD_PACKAGES

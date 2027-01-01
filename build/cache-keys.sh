#!/bin/sh
# When a script starts to use another file or setting, add it here, or CI goes
# on using the old build.
set -eu
cd "$(dirname "$0")/.."
profile=$1

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

settings() {
	for n in "$@"; do
		grep -E "^$n=" build/common.sh || die "build/common.sh does not set $n"
	done
}

files() {
	find "$@" -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum
}

hash() { sha256sum | cut -c1-32; }

# Assigned first, so that a missing setting stops the script.
qemu_src=$(settings QEMU_VERSION QEMU_SHA512)
netbsd=$(settings NETBSD_VERSION NETBSD_SETS)
cpu=$(settings CPU_LEVEL)
image=$(settings IMAGE_SIZE MOUNT_9P_URL)

echo "downloads=downloads-$(files build/common.sh build/*.lock build/mount_9p/sources.sha256 | hash)"
echo "qemu_src=qemu-src-$(echo "$qemu_src" | hash)"
echo "netbsd=netbsd-$({ echo "$netbsd"; files build/netbsd-*.sha512; } | hash)"
echo "qemu=qemu-$profile-$({
	printf '%s\n' "$qemu_src" "$cpu"
	files build/mkqemu.sh build/qemu build/apk-build.lock
} | hash)"
# GUEST_EPOCH is left out: it changes when the files under guest and
# build/mount_9p do, and the disk and guest.tar are cached together, so they
# always match.
echo "image=image-$profile-$({
	printf '%s\n' "$netbsd" "$image" "$cpu"
	files guest build/mkimage.sh build/provision.sh build/mount_9p \
		build/netbsd-*.sha512 build/pkgsrc.lock build/apk-build.lock
} | hash)"

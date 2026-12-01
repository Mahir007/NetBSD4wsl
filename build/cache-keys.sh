#!/bin/sh
# cache-keys.sh PROFILE: prints the keys CI caches each part of the build
# under, as NAME=KEY lines for $GITHUB_OUTPUT. A key hashes the files, and the
# settings from common.sh, that its part is made from, so CI reuses the part
# until one of them changes. When a script starts to use another file or
# setting, add it here, or CI goes on using the old build.
set -eu
cd "$(dirname "$0")/.."
profile=$1

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# settings NAME...: the lines of common.sh that set the NAMEs.
settings() {
	for n in "$@"; do
		grep -E "^$n=" build/common.sh || die "build/common.sh does not set $n"
	done
}

# files PATH...: the SHA-256 and name of each file under the PATHs.
files() {
	find "$@" -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum
}

hash() { sha256sum | cut -c1-32; }

# Assigned first, so that a missing setting stops the script.
qemu_src=$(settings QEMU_VERSION QEMU_SHA512)
netbsd=$(settings NETBSD_VERSION NETBSD_SETS)
cpu=$(settings CPU_LEVEL)
image=$(settings IMAGE_SIZE MOUNT_9P_URL)

# Alpine's packages, Go's modules and build cache, and the smaller downloads.
echo "downloads=downloads-$(files build/common.sh build/*.lock build/mount_9p/sources.sha256 | hash)"
# QEMU's source.
echo "qemu_src=qemu-src-$(echo "$qemu_src" | hash)"
# NetBSD's kernel, live image and sets.
echo "netbsd=netbsd-$({ echo "$netbsd"; files build/netbsd-*.sha512; } | hash)"
# mkqemu.sh's QEMU.
echo "qemu=qemu-$profile-$({
	printf '%s\n' "$qemu_src" "$cpu"
	files build/mkqemu.sh build/qemu build/apk-build.lock
} | hash)"
# mkimage.sh's disk, kernel and guest.tar. GUEST_EPOCH is left out: it changes
# when the files under guest and build/mount_9p do, and the disk and guest.tar
# are cached together, so they always match.
echo "image=image-$profile-$({
	printf '%s\n' "$netbsd" "$image" "$cpu"
	files guest build/mkimage.sh build/provision.sh build/mount_9p \
		build/netbsd-*.sha512 build/pkgsrc.lock build/apk-build.lock
} | hash)"

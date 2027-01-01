# Shared settings for the build scripts. Sourced, not run.
# shellcheck shell=sh disable=SC2034 # settings for the scripts that source this

NETBSD_VERSION=11.1
# Any NetBSD mirror works: the files are checked against build/netbsd-*.sha512.
NETBSD_MIRROR=${NETBSD_MIRROR:-https://cdn.netbsd.org/pub/NetBSD}
NETBSD_URL=$NETBSD_MIRROR/NetBSD-$NETBSD_VERSION
# xbase and xetc hold the X11 libraries and clients, for WSLg. mkimage.sh
# also takes Mesa's software renderer from xserver.
NETBSD_SETS="base comp etc games man misc modules rescue text xbase xetc"

IMAGE_SIZE=64G

# pkgsrc's binary packages for NETBSD_VERSION. The image gets pkgin and what
# it needs from here, pinned in build/pkgsrc.lock by lock-pkgsrc.sh.
PKGSRC_MIRROR=${PKGSRC_MIRROR:-https://cdn.netbsd.org/pub/pkgsrc}
PKGSRC_URL=$PKGSRC_MIRROR/packages/NetBSD/x86_64/$NETBSD_VERSION
PKGSRC_PACKAGES=pkgin

# The source of NetBSD's mount_9p, which mkimage.sh patches and builds: a
# commit on the netbsd-11 branch in NetBSD's git mirror, whose files are
# 11.1's. build/mount_9p/sources.sha256 pins each file.
MOUNT_9P_URL=https://raw.githubusercontent.com/NetBSD/src/bd093258827718678b6429ea385e8918c673db29/usr.sbin/puffs/mount_9p

QEMU_VERSION=11.1.4
QEMU_SHA512=40102a009a539f9e7836d7aa9d26a2b31bd796531fd684fc9d8a88aee1cfe3f4ed50e43c4e9fa5968465e3762fbc3e7e946120b4471c32a5941fdd224368cc6b

ALPINE_VERSION=3.24.4
ALPINE_SHA512=fca636242d782ec9c171338014bea34471b63172868898ba7bfe49a56387a2d8a1940c1602d97e470574aa17309ac79c7bcdddce1460de5454814034ec3b0374
ALPINE_MIRROR=${ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine}
ALPINE_URL=$ALPINE_MIRROR/v${ALPINE_VERSION%.*}
# The libraries the QEMU from mkqemu.sh links.
QEMU_LIBS="glib libslirp libfdt zlib pcre2 libintl"
# Packages in the rootfs: QEMU's libraries, ssh both ways, sshfs to show
# NetBSD homes to Windows, nc to relay WSLg's sockets to the guest, and
# tzdata, without which WSL does not set the time zone for vmctl to pass on.
ALPINE_PACKAGES="$QEMU_LIBS netcat-openbsd openssh-client-default openssh-keygen openssh-server sshfs tzdata"
# Packages the build uses: QEMU's build dependencies and mold, Go, GNU tar and
# the other archive tools, and git for the version. lock-apk.sh pins both
# lists, with their dependencies, in build/apk-*.lock.
BUILD_PACKAGES="build-base meson ninja python3 pkgconf bash perl flex bison linux-headers
glib-dev libslirp-dev attr-dev dtc-dev zlib-dev mold go tar gzip pigz zip qemu-img git $QEMU_LIBS"

# The launcher's source. Go checks its modules against go.sum.
WSLDL_VERSION=26032000
WSLDL_SHA256=a79f0609c5ba64d558351c2e32adb8525763d21f125ab6cffffbb64522008add
GOVERSIONINFO_VERSION=v1.7.0

DISTRO_NAME=NetBSD
PROJECT_URL=${PROJECT_URL:-https://github.com/Mahir007/NetBSD4wsl}

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# fast builds quickly, with no optimisation and full debug info. release is
# optimised for size and speed, and stripped. CI picks one from the version.
PROFILE=${PROFILE:-fast}
case $PROFILE in
fast | release) ;;
*) die "PROFILE is $PROFILE, not fast or release" ;;
esac
# Both profiles build for x86-64-v3 CPUs, which have AVX2. CI's CPUs are newer
# and would run a build that lost this setting, so the scripts check for it.
CPU_LEVEL=v3

ROOT=$(dirname "$(dirname "$(readlink -f "$0")")")
# The time files in the archives get: SOURCE_DATE_EPOCH, or the commit's.
EPOCH=${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || date +%s)}
# The time guest.tar's files get: GUEST_EPOCH, or that of the last commit to
# change guest/ or the mount_9p in it. The monitor updates NetBSD's files
# when the tar's hash changes, so the hash changes only with them.
GUEST_EPOCH=${GUEST_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct -- guest build/mount_9p 2>/dev/null || true)}
GUEST_EPOCH=${GUEST_EPOCH:-$EPOCH}
WORK=${WORK:-/var/tmp/netbsd4wsl-build}
# Downloads. NetBSD's files and QEMU's source have folders of their own, which
# CI caches by their versions and restores only for the builds that use them.
DL=$WORK/dl
NETBSD_DL=$WORK/dl-netbsd

# build_version: prints VERSION, or 0.0.0-dev+COMMIT without it.
build_version() {
	if [ -n "${VERSION:-}" ]; then
		printf '%s\n' "$VERSION"
	else
		printf '0.0.0-dev+%s\n' "$(git -C "$ROOT" rev-parse --short=7 HEAD 2>/dev/null || echo unknown)"
	fi
}

# hash_of FILE HASH: prints FILE's SHA-256 or SHA-512, whichever HASH is.
hash_of() {
	if [ "${#2}" = 64 ]; then sha256sum "$1"; else sha512sum "$1"; fi | cut -d' ' -f1
}

# fetch URL DEST HASH: download with resume until DEST matches HASH, a SHA-256
# or SHA-512.
fetch() {
	[ -f "$2" ] && [ "$(hash_of "$2" "$3")" = "$3" ] && return 0
	mkdir -p "$(dirname "$2")"
	i=0
	while [ "$i" -lt 30 ]; do
		i=$((i + 1))
		wget -c -q -T 20 -O "$2" "$1" || true
		[ "$(hash_of "$2" "$3")" = "$3" ] && return 0
		sleep 2
	done
	die "could not download $1"
}

# fetch_netbsd PATH DEST: fetches PATH, relative to the release directory on
# the mirror, and checks it against the hash this repository pins.
fetch_netbsd() {
	h=$(sed -n "s|^SHA512 ($1) = ||p" "$ROOT/build/netbsd-$NETBSD_VERSION.sha512" | tr -d '\r')
	[ -n "$h" ] || die "$1 has no hash in build/netbsd-$NETBSD_VERSION.sha512"
	fetch "$NETBSD_URL/$1" "$2" "$h"
}

MINIROOTFS=$DL/alpine-minirootfs-$ALPINE_VERSION-x86_64.tar.gz
fetch_minirootfs() {
	fetch "$ALPINE_URL/releases/x86_64/${MINIROOTFS##*/}" "$MINIROOTFS" "$ALPINE_SHA512"
}

QEMU_TAR=$WORK/dl-qemu/qemu-$QEMU_VERSION.tar.xz
fetch_qemu() {
	fetch "https://download.qemu.org/${QEMU_TAR##*/}" "$QEMU_TAR" "$QEMU_SHA512"
}

# apk_install LOCK [OPTION...]: installs the packages LOCK pins, passing apk
# the OPTIONs. Each is downloaded once and checked against its SHA-256.
apk_install() {
	_lock=$1
	shift
	while read -r _hash _path; do
		_file=$DL/apk/${_path##*/}
		(fetch "$ALPINE_URL/$_path" "$_file" "$_hash") ||
			die "if Alpine has replaced ${_path##*/}, run build/lock-apk.sh"
		set -- "$@" "$_file"
	done < "$_lock"
	apk add --quiet --no-network --repositories-file /dev/null "$@"
}

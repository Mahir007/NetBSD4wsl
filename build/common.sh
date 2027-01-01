# shellcheck shell=sh disable=SC2034 # settings for the scripts that source this

NETBSD_VERSION=11.1
NETBSD_MIRROR=${NETBSD_MIRROR:-https://cdn.netbsd.org/pub/NetBSD}
NETBSD_URL=$NETBSD_MIRROR/NetBSD-$NETBSD_VERSION
# xbase and xetc are for WSLg. mkimage.sh also takes Mesa's software renderer
# from xserver.
NETBSD_SETS="base comp etc games man misc modules rescue text xbase xetc"

IMAGE_SIZE=64G

PKGSRC_MIRROR=${PKGSRC_MIRROR:-https://cdn.netbsd.org/pub/pkgsrc}
PKGSRC_URL=$PKGSRC_MIRROR/packages/NetBSD/x86_64/$NETBSD_VERSION
PKGSRC_PACKAGES=pkgin

# A commit on the netbsd-11 branch, whose files are 11.1's.
MOUNT_9P_URL=https://raw.githubusercontent.com/NetBSD/src/bd093258827718678b6429ea385e8918c673db29/usr.sbin/puffs/mount_9p

QEMU_VERSION=11.1.4
QEMU_SHA512=40102a009a539f9e7836d7aa9d26a2b31bd796531fd684fc9d8a88aee1cfe3f4ed50e43c4e9fa5968465e3762fbc3e7e946120b4471c32a5941fdd224368cc6b

ALPINE_VERSION=3.24.4
ALPINE_SHA512=fca636242d782ec9c171338014bea34471b63172868898ba7bfe49a56387a2d8a1940c1602d97e470574aa17309ac79c7bcdddce1460de5454814034ec3b0374
ALPINE_MIRROR=${ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine}
ALPINE_URL=$ALPINE_MIRROR/v${ALPINE_VERSION%.*}
QEMU_LIBS="glib libslirp libfdt zlib pcre2 libintl"
# sshfs shows NetBSD homes to Windows, nc relays WSLg's sockets to the guest,
# and without tzdata WSL doesn't set the time zone that vmctl passes on.
ALPINE_PACKAGES="$QEMU_LIBS netcat-openbsd openssh-client-default openssh-keygen openssh-server sshfs tzdata"
BUILD_PACKAGES="build-base meson ninja python3 pkgconf bash perl flex bison linux-headers
glib-dev libslirp-dev attr-dev dtc-dev zlib-dev mold go tar gzip pigz zip qemu-img git $QEMU_LIBS"

WSLDL_VERSION=26032000
WSLDL_SHA256=a79f0609c5ba64d558351c2e32adb8525763d21f125ab6cffffbb64522008add
GOVERSIONINFO_VERSION=v1.7.0

DISTRO_NAME=NetBSD
PROJECT_URL=${PROJECT_URL:-https://github.com/Mahir007/NetBSD4wsl}

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

PROFILE=${PROFILE:-fast}
case $PROFILE in
fast | release) ;;
*) die "PROFILE is $PROFILE, not fast or release" ;;
esac
# CI's CPUs are newer and would run a build that lost this setting, so the
# scripts check for it.
CPU_LEVEL=v3

ROOT=$(dirname "$(dirname "$(readlink -f "$0")")")
EPOCH=${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || date +%s)}
# The monitor updates NetBSD's files when guest.tar's hash changes, so the
# files in it get the time of the last commit to change one.
GUEST_EPOCH=${GUEST_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct -- guest build/mount_9p 2>/dev/null || true)}
GUEST_EPOCH=${GUEST_EPOCH:-$EPOCH}
WORK=${WORK:-/var/tmp/netbsd4wsl-build}
# NetBSD's files and QEMU's source have folders of their own, because CI
# restores them only for the builds that use them.
DL=$WORK/dl
NETBSD_DL=$WORK/dl-netbsd

build_version() {
	if [ -n "${VERSION:-}" ]; then
		printf '%s\n' "$VERSION"
	else
		printf '0.0.0-dev+%s\n' "$(git -C "$ROOT" rev-parse --short=7 HEAD 2>/dev/null || echo unknown)"
	fi
}

hash_of() {
	if [ "${#2}" = 64 ]; then sha256sum "$1"; else sha512sum "$1"; fi | cut -d' ' -f1
}

# fetch URL DEST HASH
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

# fetch_netbsd PATH DEST, with PATH relative to the release's directory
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

# apk_install LOCK [APK_OPTION...]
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

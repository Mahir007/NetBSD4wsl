#!/bin/sh
# Runs in mkimage.sh's builder VM, where ld1 is the blank disk and /tmp/h the
# build's share.
set -eu
H=/tmp/h
T=/tmp/t

sets() {
	newfs -O 2 /dev/rld1a
	mkdir -p "$T"
	mount -o async /dev/ld1a "$T"

	for f in "$H"/sets/*.tar.xz; do
		echo "extracting ${f##*/}"
		tar -xJpf "$f" -C "$T"
	done
	# Mesa's software renderer, the one file of the X servers' set NetBSD
	# needs. Without it OpenGL programs exit with an X error: WSLg's X server
	# refuses the indirect rendering Mesa falls back to.
	dri=./usr/X11R7/lib/modules/dri
	tar -xJpf "$H/xserver.tar.xz" -C "$T" \
		$dri/gallium_dri.so $dri/gallium_dri.so.0 $dri/swrast_dri.so $dri/swrast_dri.so.0

	# sysupgrade's etcupdate -a replaces a file without asking while its MD5
	# matches the one recorded here, so this comes before anything below changes
	# a file. NetBSD's installer records none.
	for s in etc xetc; do
		tar -tJf "$H/sets/$s.tar.xz"
	done | sed -n 's,^\./,/,p' | while read -r f; do
		[ -f "$T$f" ] && [ ! -L "$T$f" ] && [ -s "$T$f" ] || continue
		mkdir -p "$T/var/etcupdate${f%/*}"
		md5 "$T$f" | sed "s,($T,(," > "$T/var/etcupdate$f"
	done

	chroot "$T" sh -c 'cd /dev && sh MAKEDEV all'
	# The installer normally does this. Without it HTTPS and pkg_add fail.
	chroot "$T" certctl rehash

	echo "installing pkgin"
	rm -rf "$T/tmp/packages"
	cp -R "$H/packages" "$T/tmp/packages"
	chroot "$T" env PKG_PATH=/tmp/packages pkg_add pkgin
	rm -rf "$T/tmp/packages"
	cat > "$T/usr/pkg/etc/pkgin/repositories.conf" <<'EOF'
# pkgsrc's binary packages for the NetBSD version `uname -r` shows.
https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$arch/$osrelease/All
EOF
	echo CLEANDEPENDS=yes > "$T/etc/mk.conf"

	echo "building mount_9p"
	rm -rf "$T/tmp/mount_9p"
	cp -R "$H/mount_9p" "$T/tmp/mount_9p"
	cflags=$(cat "$H/mount_9p/cflags")
	chroot "$T" sh -c "cc $cflags -dM -E -x c /dev/null" | grep -q '__AVX2__ 1' ||
		{ echo "mount_9p isn't set to build for x86-64-v3"; exit 1; }
	# The defines are the ones NetBSD's makefiles give it.
	chroot "$T" sh -c "cd /tmp/mount_9p && cc $cflags -ffile-prefix-map=/tmp/mount_9p=. \
		-D_KERNTYPES -DINET6 -o mount_9p ninepuffs.c ninebuf.c nineproto.c fs.c node.c subr.c -lpuffs -lutil"
	mkdir -p "$H/out"
	cp "$T/tmp/mount_9p/mount_9p" "$H/out/"
	rm -rf "$T/tmp/mount_9p"
}

guest() {
	# vmctl's update_guest does the same after an upgrade.
	tar -xpf "$H/guest.tar" -C "$T"
	mkdir -p "$T/var/db/netbsd4wsl"
	tar -tf "$H/guest.tar" | LC_ALL=C sort > "$T/var/db/netbsd4wsl/files"
	cp "$H/guest.id" "$T/var/db/netbsd4wsl/guest"
	chroot "$T" /bin/sh /usr/libexec/netbsd4wsl/setup

	# Not in setup, since upgrades leave home directories alone.
	# shellcheck disable=SC2016 # expanded at login
	for f in etc/skel/.profile root/.profile; do
		printf '\n# Windows programs\nPATH=${PATH}:/.wsl/bin\n' >> "$T/$f"
	done
	# shellcheck disable=SC2016 # expanded at login
	for f in etc/skel/.cshrc root/.cshrc; do
		printf '\n# Windows programs\nset path = ($path /.wsl/bin)\n' >> "$T/$f"
	done

	sync
	umount "$T"
	fsck_ffs -fy /dev/rld1a
	sync
}

case ${1:-} in
sets | guest) "$1" ;;
*) echo "usage: provision.sh sets|guest" >&2; exit 2 ;;
esac

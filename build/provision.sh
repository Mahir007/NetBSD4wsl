#!/bin/sh
# provision.sh sets|guest: runs inside the builder VM, in two stages. ld1 is
# the blank target disk; the build share is mounted at /tmp/h.
#   sets   makes the file system, installs the sets and pkgin, and builds
#          mount_9p, which mkimage.sh then adds to guest.tar
#   guest  installs guest.tar and finishes the disk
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

	# sysupgrade runs etcupdate -a, which installs a new version of a file from
	# the etc and xetc sets without asking while the file's MD5 matches the one
	# in /var/etcupdate. The installer records none. These are the stock files'
	# sums, in etcupdate's format, taken before anything below changes a file.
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

	# pkgin, which NetBSD's installer offers too. It takes packages for the
	# NetBSD version `uname -r` shows, that of the kernel NetBSD4wsl boots.
	echo "installing pkgin"
	rm -rf "$T/tmp/packages"
	cp -R "$H/packages" "$T/tmp/packages"
	chroot "$T" env PKG_PATH=/tmp/packages pkg_add pkgin
	rm -rf "$T/tmp/packages"
	cat > "$T/usr/pkg/etc/pkgin/repositories.conf" <<'EOF'
# pkgsrc's binary packages for the NetBSD version `uname -r` shows.
https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$arch/$osrelease/All
EOF
	# make clean in pkgsrc also cleans the package's dependencies.
	echo CLEANDEPENDS=yes > "$T/etc/mk.conf"

	# mount_9p with NetBSD4wsl's patch, built with the compiler and libraries
	# from the sets, and the defines NetBSD's makefiles give it.
	echo "building mount_9p"
	rm -rf "$T/tmp/mount_9p"
	cp -R "$H/mount_9p" "$T/tmp/mount_9p"
	cflags=$(cat "$H/mount_9p/cflags")
	chroot "$T" sh -c "cc $cflags -dM -E -x c /dev/null" | grep -q '__AVX2__ 1' ||
		{ echo "mount_9p isn't set to build for x86-64-v3"; exit 1; }
	chroot "$T" sh -c "cd /tmp/mount_9p && cc $cflags -ffile-prefix-map=/tmp/mount_9p=. \
		-D_KERNTYPES -DINET6 -o mount_9p ninepuffs.c ninebuf.c nineproto.c fs.c node.c subr.c -lpuffs -lutil"
	mkdir -p "$H/out"
	cp "$T/tmp/mount_9p/mount_9p" "$H/out/"
	rm -rf "$T/tmp/mount_9p"
}

guest() {
	# NetBSD4wsl's own files, from guest/ in the repository. The first boot
	# after an upgrade installs the new release's guest.tar the same way,
	# removes what this list has and the new one lacks, and runs setup again.
	tar -xpf "$H/guest.tar" -C "$T"
	mkdir -p "$T/var/db/netbsd4wsl"
	tar -tf "$H/guest.tar" | LC_ALL=C sort > "$T/var/db/netbsd4wsl/files"
	cp "$H/guest.id" "$T/var/db/netbsd4wsl/guest"
	chroot "$T" /bin/sh /usr/libexec/netbsd4wsl/setup

	# Not in setup: upgrades leave home directories alone. New users copy
	# these from /etc/skel.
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

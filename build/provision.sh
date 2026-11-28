#!/bin/sh
# Runs inside the builder VM. ld1 is the blank target disk; the build share is
# mounted at /tmp/h.
set -eu
H=/tmp/h
T=/tmp/t

newfs -O 2 /dev/rld1a
mkdir -p "$T"
mount -o async /dev/ld1a "$T"

for f in "$H"/sets/*.tar.xz; do
	echo "extracting ${f##*/}"
	tar -xJpf "$f" -C "$T"
done
# Mesa's software renderer, the one file of the X servers' set NetBSD needs.
# Without it OpenGL programs exit with an X error: WSLg's X server refuses
# the indirect rendering Mesa falls back to.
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

# wsNetBSD's own files, from guest/ in the repository. The first boot after
# an upgrade installs the new release's guest.tar the same way, removes what
# this list has and the new one lacks, and runs setup again.
tar -xpf "$H/guest.tar" -C "$T"
mkdir -p "$T/var/db/wsnetbsd"
tar -tf "$H/guest.tar" | LC_ALL=C sort > "$T/var/db/wsnetbsd/files"
cp "$H/guest.id" "$T/var/db/wsnetbsd/guest"
chroot "$T" /bin/sh /usr/libexec/wsnetbsd/setup

# Not in setup: upgrades leave home directories alone. New users copy these
# from /etc/skel.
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

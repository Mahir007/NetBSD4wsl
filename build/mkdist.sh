#!/bin/sh
# Assembles the release: Alpine's minirootfs with the packages the VM needs,
# the QEMU from mkqemu.sh, the kernel and disk from mkimage.sh, and the
# overlay in alpine/. Writes NetBSD-VERSION.zip, holding the launcher from
# mklauncher.sh and rootfs.tar.gz, and NetBSD-VERSION.wsl, the same rootfs
# for `wsl --install --from-file`.
#
# VERSION defaults to 0.0.0-dev+COMMIT, and SOURCE_DATE_EPOCH, the time the
# files get, to the commit's time.
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

OUT=$WORK/out
for f in kernel root.img guest.tar qemu/qemu-system-x86_64 qemu/qboot.rom "$DISTRO_NAME.exe"; do
	[ -f "$OUT/$f" ] || die "$OUT/$f is missing; run mkqemu.sh, mkimage.sh and mklauncher.sh first"
done
apk_install "$ROOT/build/apk-build.lock"

VERSION=$(build_version)

fetch_minirootfs
R=$WORK/rootfs
log "assembling the root filesystem"
rm -rf "$R"
mkdir -p "$R"
tar -xzpf "$MINIROOTFS" -C "$R"
world=$(cat "$R/etc/apk/world")
apk_install "$ROOT/build/apk-rootfs.lock" --root "$R"
# Installing files pins them in the world file. Name the packages instead, so
# `apk upgrade` works in the distribution.
# shellcheck disable=SC2086 # one line per package
printf '%s\n' $world $ALPINE_PACKAGES | LC_ALL=C sort -u > "$R/etc/apk/world"

cp -R "$ROOT/alpine/." "$R/"
chmod 755 "$R"/usr/libexec/wsnetbsd/*
printf '%s\n' "$VERSION" > "$R/usr/lib/wsnetbsd/version"
# The kernel's. The upgrade command says when it changes, since NetBSD's
# programs on its disk stay at the old version.
printf '%s\n' "$NETBSD_VERSION" > "$R/usr/lib/wsnetbsd/netbsd-version"
# Users log in to NetBSD. root does too; `wsl -e /bin/sh` reaches Alpine.
sed -i 's|^\(root:[^:]*:0:0:[^:]*:[^:]*\):.*|\1:/usr/libexec/wsnetbsd/shell|' "$R/etc/passwd"
echo /usr/libexec/wsnetbsd/shell >> "$R/etc/shells"

install -m 755 "$OUT/qemu/qemu-system-x86_64" "$R/usr/lib/wsnetbsd/"
# With only the rootfs's libraries, and unpacked if the profile packed it.
chroot "$R" /usr/lib/wsnetbsd/qemu-system-x86_64 --version > /dev/null ||
	die "QEMU does not start in the rootfs"
install -m 644 "$OUT/qemu/qboot.rom" "$OUT/kernel" "$OUT/guest.tar" "$R/usr/lib/wsnetbsd/"
for d in host host/keys keys guest-keys drives; do
	install -d -m 755 "$R/var/lib/wsnetbsd/$d"
done
# A qcow2 file holds only the blocks in use, so the 64 GB disk ships as about
# 1 GB that gzip compresses below, and QEMU boots it as it is.
log "converting the NetBSD disk"
qemu-img convert -O qcow2 "$OUT/root.img" "$R/var/lib/wsnetbsd/root.qcow2"
# The guest keeps its users' keys on it.
chmod 600 "$R/var/lib/wsnetbsd/root.qcow2"
# Each symlink and its target, which an upgrade makes itself.
(cd "$R" && find . -type l | sed 's|^\./||' | LC_ALL=C sort |
	while IFS= read -r l; do printf '%s\t%s\n' "$l" "$(readlink "$l")"; done) > "$WORK/links"
mv "$WORK/links" "$R/usr/lib/wsnetbsd/links"
# Everything but directories. An upgrade removes the files that the old
# release's list has and the new one's lacks.
(cd "$R" && find . ! -type d | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/files"
mv "$WORK/files" "$R/usr/lib/wsnetbsd/files"

DIST=$OUT/dist
rm -rf "$DIST"
mkdir -p "$DIST/zip"
log "writing rootfs.tar.gz"
(cd "$R" && ls -A) | LC_ALL=C sort > "$WORK/rootfs.list"
# pigz compresses on every CPU, and writes the same bytes for any number of
# them. Level 9 makes the archive about 1% smaller than 6, and takes four
# times as long.
case $PROFILE in
fast) level=6 ;;
release) level=9 ;;
esac
tar -C "$R" --create --numeric-owner --sort=name --mtime="@$EPOCH" \
	--pax-option=exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime \
	--files-from="$WORK/rootfs.list" | pigz -n "-$level" > "$DIST/zip/rootfs.tar.gz"

# No preset.json: its wslversion makes wsldl run `wsl --set-version`, which
# fails on a distribution that is already WSL 2, the default.
cp "$OUT/$DISTRO_NAME.exe" "$DIST/zip/$DISTRO_NAME.exe"
touch -d "@$EPOCH" "$DIST/zip"/*
ZIP=$DIST/$DISTRO_NAME-$VERSION.zip
WSL=$DIST/$DISTRO_NAME-$VERSION.wsl
(cd "$DIST/zip" && zip -q -X -0 "$ZIP" "$DISTRO_NAME.exe" rootfs.tar.gz)
cp "$DIST/zip/rootfs.tar.gz" "$WSL"
rm -rf "$DIST/zip"
(cd "$DIST" && for f in *.zip *.wsl; do sha256sum "$f" > "$f.sha256"; done)

for f in "$ZIP" "$WSL"; do
	log "built $f ($(du -m "$f" | cut -f1) MiB)"
done

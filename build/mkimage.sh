#!/bin/sh
# Builds the NetBSD root disk, root.qcow2, and the kernel and guest.tar that go
# with it, in $WORK/out. Linux cannot write FFS, so the official live image
# runs as a builder VM and provisions a blank disk.
#
# CI caches the result under a key from build/cache-keys.sh, which lists the
# files and settings it is made from.
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

# The builder VM runs on the QEMU this project ships, so the build needs no
# other QEMU.
QEMU_BIN=$WORK/out/qemu/qemu-system-x86_64
[ -x "$QEMU_BIN" ] || die "$QEMU_BIN is missing; run mkqemu.sh first"
[ -w /dev/kvm ] || die "/dev/kvm is not writable"
apk_install "$ROOT/build/apk-build.lock"

log "fetching NetBSD $NETBSD_VERSION"
fetch_netbsd amd64/binary/kernel/netbsd-MICROVM.gz "$NETBSD_DL/netbsd-MICROVM.gz"
LIVE=NetBSD-$NETBSD_VERSION-amd64-live.img.gz
fetch_netbsd "images/$LIVE" "$NETBSD_DL/$LIVE"
SHARE=$WORK/share
rm -rf "$SHARE"
mkdir -p "$SHARE/sets"
for s in $NETBSD_SETS kern-MICROVM; do
	fetch_netbsd "amd64/binary/sets/$s.tar.xz" "$NETBSD_DL/sets/$s.tar.xz"
	ln "$NETBSD_DL/sets/$s.tar.xz" "$SHARE/sets/$s.tar.xz"
done
# Outside sets/: provision.sh takes only Mesa's software renderer from it.
fetch_netbsd amd64/binary/sets/xserver.tar.xz "$NETBSD_DL/sets/xserver.tar.xz"
ln "$NETBSD_DL/sets/xserver.tar.xz" "$SHARE/xserver.tar.xz"

log "fetching pkgin"
mkdir -p "$SHARE/packages"
while read -r hash path; do
	(fetch "$PKGSRC_URL/$path" "$DL/pkgsrc/${path##*/}" "$hash") ||
		die "if pkgsrc has replaced ${path##*/}, run build/lock-pkgsrc.sh"
	ln "$DL/pkgsrc/${path##*/}" "$SHARE/packages/"
done < "$ROOT/build/pkgsrc.lock"

[ -f "$NETBSD_DL/netbsd-MICROVM" ] || gunzip -k "$NETBSD_DL/netbsd-MICROVM.gz"
[ -f "$WORK/live.img" ] || gunzip -kc "$NETBSD_DL/$LIVE" > "$WORK/live.img"

cp "$ROOT/build/provision.sh" "$SHARE/"

# NetBSD's mount_9p shows every file as root's: it ignores the numeric owner
# QEMU sends. provision.sh builds it with the patch that uses the owner,
# against the sets it installs, and the build goes into guest.tar.
log "fetching mount_9p's source"
mkdir -p "$SHARE/mount_9p"
while read -r hash file; do
	fetch "$MOUNT_9P_URL/$file" "$DL/mount_9p/$hash" "$hash"
	cp "$DL/mount_9p/$hash" "$SHARE/mount_9p/$file"
done < "$ROOT/build/mount_9p/sources.sha256"
patch -s -d "$SHARE/mount_9p" -p1 < "$ROOT/build/mount_9p/numeric-owner.patch"
case $PROFILE in
fast) cflags='-O0 -g' ;;
release) cflags='-O3 -flto -ffunction-sections -fdata-sections -Wl,--gc-sections -s' ;;
esac
echo "-march=x86-64-$CPU_LEVEL $cflags" > "$SHARE/mount_9p/cflags"

VM=$WORK/vm
rm -rf "$VM"
mkdir -p "$VM" "$WORK/out"
IMG=$VM/root.img
truncate -s "$IMAGE_SIZE" "$IMG"

mkfifo "$VM/ser.in" "$VM/ser.out"
: > "$VM/builder.log"
cat "$VM/ser.out" >> "$VM/builder.log" &
READER=$!

log "booting builder VM"
"$QEMU_BIN" -L "$WORK/out/qemu" \
	-M microvm,x-option-roms=off,rtc=on,acpi=off,pic=off,accel=kvm \
	-m 2048 -smp "$(nproc)" -cpu host,+invtsc \
	-kernel "$NETBSD_DL/netbsd-MICROVM" -append "root=dk1 console=com rw" \
	-global virtio-mmio.force-legacy=false \
	-device virtio-blk-device,drive=live \
	-drive file="$WORK/live.img",format=raw,if=none,id=live,snapshot=on \
	-device virtio-blk-device,drive=target \
	-drive file="$IMG",format=raw,if=none,id=target,cache=unsafe \
	-fsdev local,id=share,path="$SHARE",security_model=none \
	-device virtio-9p-device,fsdev=share,mount_tag=share \
	-device virtio-rng-device \
	-display none -no-reboot -nodefaults -serial pipe:"$VM/ser" &
QEMU=$!
trap 'kill $QEMU $READER 2>/dev/null || true' EXIT

# vm_die MESSAGE: shows the end of the builder VM's console, where CI's log
# shows it too, and stops.
vm_die() {
	tr -d '\r' < "$VM/builder.log" | tail -n 40 | sed 's/^/  /' >&2
	die "$1; see $VM/builder.log"
}

# waitfor REGEX SECONDS
waitfor() {
	n=$(($2 * 4))
	while [ "$n" -gt 0 ]; do
		tr -d '\r' < "$VM/builder.log" | grep -q "$1" && return 0
		kill -0 "$QEMU" 2>/dev/null || vm_die "builder VM exited"
		sleep 0.25
		n=$((n - 1))
	done
	vm_die "timed out waiting for '$1'"
}
send() { printf '%s\n' "$1" > "$VM/ser.in"; }

waitfor 'login: *$' 120
send root
waitfor '^netbsd# *$' 30
log "provisioning (see $VM/builder.log)"
send 'mkdir -p /tmp/h && mount_9p -cu /dev/vio9p0 /tmp/h'
# provision STAGE SECONDS: runs provision.sh STAGE in the builder VM. The
# quotes keep the command line, which the console echoes, from matching.
provision() {
	send "sh /tmp/h/provision.sh $1; echo $1-\"\"done=\$?"
	waitfor "$1-done=" "$2"
	tr -d '\r' < "$VM/builder.log" | grep -q "$1-done=0" || vm_die "provisioning failed"
}
provision sets 1200
[ -f "$SHARE/out/mount_9p" ] || vm_die "provision.sh built no mount_9p"

# guest/ with its modes, and the mount_9p just built. provision.sh installs
# it, and mkdist.sh puts the same file in the Alpine layer, which installs it
# in the guest after an upgrade. Its hash tells the guest's copy from another
# release's.
G=$WORK/guest
rm -rf "$G"
cp -R "$ROOT/guest" "$G"
cp "$SHARE/out/mount_9p" "$G/usr/libexec/netbsd4wsl/"
find "$G" -type f -exec chmod 644 {} +
chmod 555 "$G/etc/rc.d/netbsd4wsl" "$G"/usr/libexec/netbsd4wsl/* "$G"/usr/local/bin/*
(cd "$G" && find . -type f | LC_ALL=C sort) |
	tar -C "$G" -cf "$WORK/out/guest.tar" --format=ustar --no-recursion \
		--owner=0 --group=0 --numeric-owner --mtime="@$GUEST_EPOCH" -T -
cp "$WORK/out/guest.tar" "$SHARE/"
sha256sum "$WORK/out/guest.tar" | cut -d' ' -f1 > "$SHARE/guest.id"
provision guest 600

kill "$QEMU" 2>/dev/null || true
wait "$QEMU" 2>/dev/null || true
cp "$NETBSD_DL/netbsd-MICROVM" "$WORK/out/kernel"
# A qcow2 file holds only the blocks in use, so the 64 GB disk ships as about
# 1 GB, and QEMU boots it as it is.
log "converting the disk to qcow2"
qemu-img convert -O qcow2 "$IMG" "$WORK/out/root.qcow2"
log "built $WORK/out/root.qcow2 ($(du -m "$WORK/out/root.qcow2" | cut -f1) MiB, $IMAGE_SIZE for NetBSD)"

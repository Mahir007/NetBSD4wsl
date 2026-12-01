#!/bin/sh
# Builds a QEMU that can only run a KVM microvm with the devices this project
# uses. Run on Alpine, so the binary links against the libraries in the rootfs.
#
# CI keys its cache of the result on this file, build/qemu, apk-build.lock,
# the profile, and QEMU_VERSION, QEMU_SHA512 and CPU_LEVEL from common.sh.
# Add any other setting from common.sh that this script starts to use to the
# key in ci.yml.
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

apk_install "$ROOT/build/apk-build.lock"

SRC=$WORK/qemu-$QEMU_VERSION
fetch_qemu

rm -rf "$SRC"
mkdir -p "$WORK"
tar -xJf "$QEMU_TAR" -C "$WORK"
patch -d "$SRC" -p1 < "$ROOT/build/qemu/9p-readdir-skip-unstatable.patch"
cp "$ROOT/build/qemu/microvm-wsl.mak" "$SRC/configs/devices/x86_64-softmmu/"

case $PROFILE in
fast)
	# QEMU builds with debug info by default. Unoptimised code calls into
	# libgcc, which the rootfs has no shared copy of.
	set -- -Doptimization=0 --extra-ldflags='-fuse-ld=mold -static-libgcc'
	;;
release)
	set -- -Doptimization=3 --enable-lto --disable-debug-info \
		--extra-cflags='-ffunction-sections -fdata-sections' --extra-ldflags=-Wl,--gc-sections
	;;
esac

log "configuring QEMU $QEMU_VERSION ($PROFILE)"
mkdir "$SRC/out"
cd "$SRC/out"
../configure --target-list=x86_64-softmmu \
	--without-default-features --without-default-devices \
	--with-devices-x86_64=microvm-wsl \
	--enable-kvm --enable-slirp --enable-virtfs --enable-attr --enable-fdt=system \
	--disable-tcg --disable-install-blobs --disable-docs --disable-tools \
	--disable-guest-agent --enable-trace-backends=nop \
	--extra-cflags="-march=x86-64-$CPU_LEVEL" "$@"

log "compiling"
ninja qemu-system-x86_64

mkdir -p "$WORK/out/qemu"
BIN=$WORK/out/qemu/qemu-system-x86_64
install -m 755 qemu-system-x86_64 "$BIN"
install -m 644 ../pc-bios/qboot.rom "$WORK/out/qemu/"
# Before packing, which hides the libraries from ldd.
ldd "$BIN"
if [ "$PROFILE" = release ]; then
	strip --strip-all "$BIN"
	upx -q --best --lzma "$BIN" >/dev/null
fi
log "built $WORK/out/qemu ($(du -sk "$WORK/out/qemu" | cut -f1) KiB)"

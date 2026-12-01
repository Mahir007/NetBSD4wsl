#!/bin/sh
# Copies the QEMU source that mkqemu.sh builds from, as QEMU publishes it, to
# $WORK/out/dist. QEMU is under the GPL, so a published release carries the
# source of the QEMU in it. The patch and the build options are in this
# repository, which GitHub attaches to each release.
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

fetch_qemu
mkdir -p "$WORK/out/dist"
cp "$QEMU_TAR" "$WORK/out/dist/"
log "copied ${QEMU_TAR##*/} to $WORK/out/dist"

#!/bin/sh
# QEMU is under the GPL, so a published release carries its source. The patch
# and the build options are in the source code GitHub attaches to the release.
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

fetch_qemu
mkdir -p "$WORK/out/dist"
cp "$QEMU_TAR" "$WORK/out/dist/"
log "copied ${QEMU_TAR##*/} to $WORK/out/dist"

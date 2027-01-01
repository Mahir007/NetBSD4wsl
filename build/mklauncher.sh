#!/bin/sh
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

apk_install "$ROOT/build/apk-build.lock"

SRC=$WORK/wsldl-$WSLDL_VERSION
fetch "https://github.com/yuk7/wsldl/archive/refs/tags/$WSLDL_VERSION.tar.gz" \
	"$DL/wsldl-$WSLDL_VERSION.tar.gz" "$WSLDL_SHA256"
rm -rf "$SRC"
tar -xzf "$DL/wsldl-$WSLDL_VERSION.tar.gz" -C "$WORK"

# Go's caches go with the downloads, which CI caches. -buildvcs=false because
# WORK can be inside this repository, whose commit isn't wsldl's.
export GOTOOLCHAIN=local GOFLAGS="-trimpath -modcacherw -buildvcs=false" GOMODCACHE="$DL/gomod" GOCACHE="$DL/gocache"
cd "$SRC/src"
log "building $DISTRO_NAME.exe ($PROFILE)"
# Task Manager lists the process by its description.
go run "github.com/josephspurrier/goversioninfo/cmd/goversioninfo@$GOVERSIONINFO_VERSION" \
	-64 -icon "$ROOT/alpine/usr/lib/netbsd4wsl/netbsd.ico" \
	-description "$DISTRO_NAME" -original-name "$DISTRO_NAME.exe" \
	-o resource.syso versioninfo.json

v=github.com/yuk7/wsldl/version
ldflags="-buildid= -X $v.project=NetBSD4wsl -X $v.version=$(build_version) -X $v.url=$PROJECT_URL"
case $PROFILE in
fast) set -- '-gcflags=all=-N -l' ;;
release)
	set --
	ldflags="-s -w $ldflags"
	;;
esac
EXE=$WORK/out/$DISTRO_NAME.exe
mkdir -p "$WORK/out"
GOOS=windows GOARCH=amd64 GOAMD64=$CPU_LEVEL CGO_ENABLED=0 go build "$@" -ldflags "$ldflags" -o "$EXE"
go version -m "$EXE" | grep -q "GOAMD64=$CPU_LEVEL$" || die "$DISTRO_NAME.exe isn't built for x86-64-$CPU_LEVEL"
log "built $EXE ($(du -k "$EXE" | cut -f1) KiB)"

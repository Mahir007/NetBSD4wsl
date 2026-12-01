#!/bin/sh
# Pins the packages from pkgsrc that the image gets: PKGSRC_PACKAGES and the
# packages they depend on, from pkgsrc's binary packages for NETBSD_VERSION.
# Writes each, with its SHA-256, to build/pkgsrc.lock. Run it to take
# pkgsrc's new builds. It needs wget, gzip and awk, as on Alpine.
set -eu
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

L=$WORK/lock-pkgsrc
rm -rf "$L"
mkdir -p "$L"
wget -q -O "$L/pkg_summary.gz" "$PKGSRC_URL/All/pkg_summary.gz"

# Lists the file of each package needed. A dependency is a pattern such as
# "sqlite3>=3.51.1". This takes the one package with that name, and pkg_add
# checks the version when provision.sh installs it.
gzip -dc "$L/pkg_summary.gz" | awk -v want="$PKGSRC_PACKAGES" '
	# name("sqlite3-3.53.4") and name("sqlite3>=3.51.1") are both "sqlite3".
	function name(s) {
		if (s ~ /[<>=]/) sub(/[<>=].*$/, "", s)
		else sub(/-[^-]*$/, "", s)
		return s
	}
	BEGIN { RS = ""; FS = "\n" }
	{
		n = ""; f = ""; d = ""
		for (i = 1; i <= NF; i++) {
			if ($i ~ /^PKGNAME=/) n = substr($i, 9)
			else if ($i ~ /^FILE_NAME=/) f = substr($i, 11)
			else if ($i ~ /^DEPENDS=/) d = d " " name(substr($i, 9))
		}
		if (n == "") next
		k = name(n)
		count[k]++
		file[k] = f != "" ? f : n ".tgz"
		deps[k] = d
	}
	END {
		m = split(want, queue, " ")
		for (i = 1; i <= m; i++) {
			k = queue[i]
			if (k in done) continue
			done[k] = 1
			if (count[k] != 1) {
				printf "lock-pkgsrc.sh: pkgsrc has %d packages named %s\n", count[k], k > "/dev/stderr"
				bad = 1
				continue
			}
			print file[k]
			c = split(deps[k], more, " ")
			for (j = 1; j <= c; j++) queue[++m] = more[j]
		}
		exit bad
	}' > "$L/files"

while read -r f; do
	wget -q -O "$L/$f" "$PKGSRC_URL/All/$f"
done < "$L/files"
while read -r f; do
	printf '%s  All/%s\n' "$(sha256sum "$L/$f" | cut -d' ' -f1)" "$f"
done < "$L/files" | LC_ALL=C sort -k2 > "$ROOT/build/pkgsrc.lock"
log "pinned $(wc -l < "$ROOT/build/pkgsrc.lock") packages in build/pkgsrc.lock"
rm -rf "$L"

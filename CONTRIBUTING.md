# Contributing

## Layout

| Path | What it is |
|---|---|
| `alpine/` | Files copied over Alpine's minirootfs. |
| `alpine/usr/libexec/netbsd4wsl` | The Alpine side. `vmctl` starts the monitor, which boots and halts NetBSD. `shell` is every user's login shell. `hostcall` runs the guest's requests. `common` has the paths, settings and functions the others source. `oobe` is the first-run setup, and `adduser`, `upgrade`, `compact` and `console` are the commands the README describes. |
| `alpine/usr/lib/netbsd4wsl` | The sshd configuration for the guest's requests, and the icon. The build adds QEMU and its firmware, the kernel, `guest.tar`, the version and the file lists. |
| `guest/` | Files installed over the NetBSD sets, and in existing installs after an upgrade. |
| `guest/etc/rc.d/netbsd4wsl` | Runs `init` and `watch` at boot, and unmounts the shares at a halt. |
| `guest/usr/libexec/netbsd4wsl` | The NetBSD side. `init` mounts the shares and prints the host key at boot. `setup` writes the settings into NetBSD's configuration files. `watch` forwards ports and follows Windows' clock and time zone. `hostcall` sends requests to Alpine. |
| `guest/usr/local/bin` | `winexec` and `wslpath`, which go through `hostcall`. |
| `build/` | Build scripts, pinned hashes, QEMU's device list, the patches and the release notes script. |
| `test/smoke.sh` | Boots the rootfs and checks it, without Windows. |
| `test/release-notes.sh` | Checks `build/release-notes.sh` against a temporary repository. |
| `docs/assets` | The README's logo. |

## Building

The build runs on Alpine Linux x86_64, as root, with `/dev/kvm`. An Alpine WSL
distribution works, as does a container:

```
docker run --rm -it --device /dev/kvm -v "$PWD:/src" -w /src alpine:3.24.4
```

The scripts install the packages pinned in `build/apk-build.lock`.

```
sh build/mkqemu.sh       # QEMU with only the microvm devices used, the slowest step
sh build/mkimage.sh      # the NetBSD disk, about 1 minute
sh build/mklauncher.sh   # NetBSD.exe, about 20 seconds
sh build/mkdist.sh       # the .zip and .wsl, about 30 seconds
```

The archives are in `$WORK/out/dist`. These variables change the build:

| Variable | Default | |
|---|---|---|
| `WORK` | `/var/tmp/netbsd4wsl-build` | Where the downloads and everything the build makes go |
| `VERSION` | `0.0.0-dev+COMMIT` | The version the release reports |
| `PROFILE` | `fast` | How QEMU, `NetBSD.exe` and `mount_9p` are compiled, and how hard `rootfs.tar.gz` is compressed |
| `SOURCE_DATE_EPOCH` | The commit's time | The time the archives' files get |
| `GUEST_EPOCH` | The time of the last commit to change `guest/` or `build/mount_9p` | The time `guest.tar`'s files get |
| `NETBSD_MIRROR`, `PKGSRC_MIRROR`, `ALPINE_MIRROR` | NetBSD's and Alpine's CDNs | Where to download from |
| `PROJECT_URL` | This repository | The URL `NetBSD.exe --version` prints |

| Profile | QEMU | `NetBSD.exe` | `mount_9p` | `rootfs.tar.gz` |
|---|---|---|---|---|
| `fast`, the default | `-O0` with debug info, linked with mold | No optimisation, with debug info | `-O0` with debug info | `pigz -6` |
| `release` | `-O3` with LTO and unused sections removed, stripped | Stripped | `-O3` with LTO and unused sections removed, stripped | `pigz -9` |

All three build for x86-64-v3 CPUs, which have AVX2, and the scripts stop when
a compiler doesn't get that setting. CI builds development, alpha and beta
versions with `fast`, and release candidates and releases with `release`.

The archives list their files in a fixed order, with numeric owners and the
commit's time, or `SOURCE_DATE_EPOCH`. Two builds of the same commit still
differ, because `mkimage.sh` makes a new file system each time, unless CI
reuses a cached disk.

### The disk

`mkimage.sh` cannot write FFS from Linux, so it boots NetBSD's live image as a
builder VM. `build/provision.sh` runs inside it, creates the file system on a
blank 64 GB sparse disk and extracts the sets into it. Before it changes any
file, it records the MD5 of each file from the etc and xetc sets in
`/var/etcupdate`, in the format `etcupdate -a` reads. NetBSD's installer
records none, and without them etcupdate asks about every file that a new
version changes. `mkimage.sh` then converts the disk to qcow2, which holds
only the blocks in use and boots without unpacking.

`mklauncher.sh` compiles wsldl from source, since the released `wsldl.exe` has
no icon. `alpine/usr/lib/netbsd4wsl/netbsd.ico` is the icon for the launcher
and for the Start menu entry of a `.wsl` install.

## Tests

`test/smoke.sh` boots the rootfs as a container and checks sessions, users,
the guest's calls into Alpine, port forwarding, the idle halt, the update of
NetBSD's files, and upgrades to the same release, which it reads from
`/dist`: one that runs to the end, and one that it stops partway and then
runs again:

```
docker import "$WORK/out/dist/NetBSD-VERSION.wsl" netbsd4wsl
docker run --rm --device /dev/kvm --device /dev/fuse \
  --cap-add SYS_ADMIN --security-opt apparmor=unconfined \
  --tmpfs /mnt/z --tmpfs /mnt/wslg -v "$PWD/test:/test:ro" -v "$WORK/out/dist:/dist:ro" \
  netbsd4wsl /bin/sh /test/smoke.sh
```

`vmctl` mounts the drives it shares, and the test mounts a copy of
`/proc/cpuinfo` without AVX2 over the real one. Both need `SYS_ADMIN` and no
AppArmor profile. sshfs needs `/dev/fuse` to mount NetBSD homes. `/mnt/z`
stands in for a Windows drive, and `/mnt/wslg` for the mounts NetBSD must not
see. The `console` script needs a terminal, so the smoke test only checks that
the console has a login prompt.

The lint and the release notes' tests:

```
docker run --rm -v "$PWD:/repo" -w /repo koalaman/shellcheck:v0.11.0 \
  build/*.sh test/*.sh alpine/usr/libexec/netbsd4wsl/* \
  guest/etc/rc.d/netbsd4wsl guest/usr/libexec/netbsd4wsl/* guest/usr/local/bin/*
docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12 -color
sh test/release-notes.sh
```

## Trying a build in WSL

Windows programs, Explorer access and the default user need a real WSL
install. Install the build under another name, next to your own NetBSD:

```
wsl --install --from-file NetBSD-VERSION.wsl --name NetBSD-test --location C:\WSL\NetBSD-test
```

`gh run download RUN -n release-windows` fetches the archives a CI run built. To try
an upgrade, install the older build that way, close its windows, and upgrade
it to the newer one:

```
wsl -d NetBSD-test -u root -e /usr/libexec/netbsd4wsl/upgrade NetBSD-NEW.wsl
```

The monitor reads `vmctl` and `common` when the distribution starts. After
changing them in a test install, run `wsl --terminate NetBSD-test`: NetBSD
restarting alone keeps the old ones. `wsl --unregister NetBSD-test` removes
the install.

## Debugging

The logs are in the Alpine layer:

| File | |
|---|---|
| `/run/netbsd4wsl/monitor.log` | What the monitor did since it started |
| `/run/netbsd4wsl/qemu.log` | What QEMU printed since NetBSD last started |
| `/run/netbsd4wsl/console.log` | NetBSD's console since it last started |

`wsl -d NetBSD -u root -e /bin/sh` opens a root shell in Alpine without
starting NetBSD. There, `/usr/libexec/netbsd4wsl/vmctl status` says whether
NetBSD is running. The README's console section covers a NetBSD whose sshd
does not answer.

When `mkimage.sh` fails, it shows the end of the builder VM's console. The
whole console is in `$WORK/vm/builder.log`.

## How it works

### Sessions

WSL starts `vmctl boot` from `/etc/wsl.conf`. It starts the monitor, the only
process that starts or stops QEMU. The monitor boots NetBSD when the first
session appears, so `wsl -e` into Alpine leaves it off, and halts it when no
session has been attached for `IDLE_HALT_SECONDS`.

Every user's login shell in Alpine is `/usr/libexec/netbsd4wsl/shell`. It
registers a session file in `/run/netbsd4wsl/sessions`, waits for
`/run/netbsd4wsl/ready`, and runs the command or a login shell in NetBSD over
ssh, through a QEMU port forward on 127.0.0.1. The monitor takes the first
free port from 22022 up, since all WSL distributions share one network
namespace, and writes it to `/run/netbsd4wsl/ssh-port`.

The monitor writes `ready` when the guest's sshd answers. If it has not
answered 60 seconds after the boot, the monitor writes
`/run/netbsd4wsl/failed`, which makes logins fail without waiting, and keeps
asking. It removes `failed` when sshd answers or QEMU stops.

### Calls into Alpine

The other direction uses a slirp `guestfwd` rule. A guest connection to
`10.0.2.100:22` makes QEMU start `sshd -i` in Alpine with
`alpine/usr/lib/netbsd4wsl/sshd_config`, whose forced command is
`alpine/usr/libexec/netbsd4wsl/hostcall`. The guest uses it to run Windows
programs, translate paths, forward ports and read the time. Ports 6000 and
4713 on the same address relay to WSLg's X server and PulseAudio sockets with
`nc -U`. The login shim sets `DISPLAY` and `PULSE_SERVER` to match when those
sockets exist. Nothing listens on a port in WSL's network namespace, which
every distribution shares.

Any NetBSD user can run programs in Alpine as themselves, through
`hostcall`. `root.qcow2`, which holds NetBSD's keys, is readable only by root.

### Shares

NetBSD's 9p client ignores the permission bits, so every process in NetBSD
can read everything QEMU shares with it. The shares hold nothing secret:

- `/.wsl` is `/var/lib/netbsd4wsl/host`, read-only.
- `/mnt` is `/var/lib/netbsd4wsl/drives`, where `vmctl` bind-mounts each
  Windows drive on a read-only tmpfs before QEMU starts. The rest of Alpine's
  `/mnt` holds WSL's and WSLg's mounts, among them Alpine's root file system
  at `/mnt/wslg/distro`. Where `vmctl` cannot mount, NetBSD's `/mnt` is
  empty. WSL's `wslpath` names these mounts while they exist, so `hostcall`
  and `upgrade` turn its paths back into `/mnt` ones.

### Keys

Each user has a key for each direction. Alpine's is in
`/var/lib/netbsd4wsl/keys/USER`, readable by the user and root, and logs the
user in to NetBSD, whose sshd finds its public half in `/.wsl/keys`. NetBSD's
is in `/var/db/netbsd4wsl/keys/USER` in NetBSD, readable by the user and root,
and is what `hostcall` calls into Alpine with. NetBSD generates it, and the
Alpine sshd for the guest accepts its public half from
`/var/lib/netbsd4wsl/guest-keys`. Private keys never leave the system that
uses them. `adduser` sets up a user's keys, and puts back missing ones when
it's run again for the same name. Each time NetBSD boots, the monitor sets up
root's, and a NetBSD key for any user that has lost theirs.
`hostcall`'s ssh control socket is in `/var/db/netbsd4wsl/ctl/USER`, where
only the user can write.

Each side's ssh accepts only the other's own host key. The guest's `hostcall`
takes Alpine's from `/.wsl/known_hosts`, which only Alpine can write.
NetBSD's comes from its console. At each boot `vmctl` writes a new random id
to `/.wsl/boot-id`, and the guest's `init` prints the id and sshd's Ed25519
key on the console. rc runs `init` before `LOGIN`, so before cron, sshd or
anything else a user could start, and nothing in the guest can read the id
before `init` mounts `/.wsl`. The monitor writes the key from the first line
in `console.log` with the id to `/run/netbsd4wsl/known_hosts`, which
`ssh_guest` and sshfs use. Until that line appears, nothing connects to the
guest.

QEMU's forward also makes NetBSD's sshd reachable from Windows localhost,
so `setup` turns off its password logins.

### Ports, the clock and the time zone

The guest's `watch` script sends its listening ports to `hostcall`, which adds
and removes forwards on one ssh connection into the guest (`ssh -O forward`).
QEMU's `hostfwd` can only reach the guest's external address, while the
guest's sshd opens each connection from inside and reaches programs that
listen only on localhost. WSL forwards those Alpine listeners to Windows. The
same script resets the clock when it drifts from Alpine's.

WSL gives Alpine Windows' time zone when tzdata has it, and writes its name
to `/etc/timezone`. `vmctl` copies that to `/.wsl/timezone`, where the
guest's `init` takes it at boot. `watch` asks `hostcall` for it every 30
seconds, to follow a change.

### Home folders

The monitor mounts a user's NetBSD home over their Alpine home with sshfs
while they have a session. Windows sees Alpine's files through WSL's 9p
server, as the default user, and so sees the NetBSD home. Without a
session it sees the Alpine home, which `adduser` and the monitor make a
read-only folder of root's with a note in it. A file saved there would
otherwise be hidden under the NetBSD home at the next session.

### The default user

`wsl --manage --set-default-user` stops the distribution at once, so the
first-run script leaves the user in `/var/lib/netbsd4wsl/default-user` and
the monitor applies it after the next idle halt.

### Firmware tables

QEMU's microvm machine has no SMBIOS tables, so `vmctl` writes a system table
naming WSL and passes it to the qboot firmware over fw_cfg, the way QEMU's PC
machines do. NetBSD reads it as `machdep.dmi.*`.

### Halting

The microvm machine has no ACPI, so NetBSD can halt but not power off. `vmctl`
halts it with `rc.shutdown` and `halt`, waits for the console to say so, and
kills QEMU. `shutdown(8)` takes too long: WSL stops the distribution 15
seconds after the last session.

NetBSD frees a deleted file's blocks in the background, about 1 GB every 8
seconds in the VM. On a journaled file system, a halt before that finishes
leaks the blocks until a full fsck, which the clean journal never triggers.
`guest/etc/rc.d/netbsd4wsl` keeps `/var/db/netbsd4wsl.running` from boot
until a stop that finds free space settled, and `rc.conf` forces a full fsck
at boot while it exists.

### The console

QEMU's serial console is the socket `/run/netbsd4wsl/console.sock`, which it
also logs to `console.log`. The `console` script registers a session but does
not wait for `ready`, and connects the terminal to the socket with `nc -U`.
It makes Ctrl-] the terminal's only signal key, so Ctrl-C and Ctrl-Z reach
NetBSD and Ctrl-] stops nc. QEMU serves one client at a time, so the script
holds `console.lock` and a second console refuses to start.

### Speed

NetBSD gets half of WSL's CPUs. Unmapping a page in NetBSD waits for every
CPU to answer, and with all of WSL's CPUs some are busy running QEMU and
Alpine. Files on Windows drives read
at about 30 MB/s the first time, because NetBSD's kernel reads them 16 KiB at
a time and waits for each read. `compact` fills the free space with four
writers, which is about twice as fast as one. More are no faster.

### Upgrades

The installed `upgrade` reads the whole new archive, so gzip's checksum stops
a damaged download, and then runs the archive's own `upgrade` from a
temporary directory. Each release decides how it is installed that way. The
archive's copy must not source the installed scripts, which are the old
release's.

That copy stops the monitor and NetBSD, writes the version it installs to
`/var/lib/netbsd4wsl/upgrading`, and extracts the archive over `/`, except
the paths in its `KEEP` list, the account files and the symlinks. busybox tar
removes each old symlink to an absolute path when it reaches it, and makes
the new one only at the end. `/bin/sh` and the other busybox commands are
such symlinks, so they would be missing until then. `mkdist.sh` lists the
release's symlinks in `/usr/lib/netbsd4wsl/links`, and the upgrade makes each
one that changed beside its path and renames it over the old one.
`/etc/passwd`, `/etc/shadow` and `/etc/group` get the release's accounts
plus the users and groups only the installed files have. Each is written to
a new file and renamed over the old one, so the users are never missing,
wherever WSL stops the upgrade. It then removes the files that the old
`/usr/lib/netbsd4wsl/files` lists and the new one does not, removes
`upgrading`, and starts the new monitor. While `upgrading` exists, `vmctl`
does not start NetBSD and says to run the upgrade again.

### NetBSD's files

`mkimage.sh` packs `guest/` and the `mount_9p` it builds into `guest.tar`,
which `provision.sh` installs in the image and `mkdist.sh` puts in
`/usr/lib/netbsd4wsl`. Its files get the time of the last commit to change
`guest/` or `build/mount_9p`, so its hash changes only with them and with
the profile. CI passes that time in as `GUEST_EPOCH`, since git in the build
container refuses a checkout another user owns. The guest keeps the
hash of the tar it last installed in `/var/db/netbsd4wsl/guest`, and its file
list in `/var/db/netbsd4wsl/files`. When the hash differs from the Alpine
layer's tar, the monitor installs the tar over ssh, removes the files the old
list has and the new one lacks, runs `setup`, and boots NetBSD again before
any login.

`guest/usr/libexec/netbsd4wsl/setup` writes NetBSD4wsl's settings into
NetBSD's configuration files between marks, and replaces them on each run. A
change to NetBSD that is not a file in `guest/` belongs in `setup`, or
existing installs never get it. Defaults the user owns afterwards are the
exception, such as pkgin's repository, `/etc/mk.conf` and the PATH lines in
`.profile`. `provision.sh` writes them once, for new installs, and upgrades
leave them alone.

## Patches

### QEMU

`build/qemu/microvm-wsl.mak` lists the devices QEMU is built with. QEMU's 9p
server fails a directory listing at the first entry it cannot stat, or whose
link it cannot read. `ls` and most other programs take the error for the end
of the directory, so they show only part of it. `pagefile.sys` is such an
entry, and so is a junction to a volume, such as the one Google Drive makes
in a Windows profile. `build/qemu/9p-readdir-skip-unstatable.patch` leaves
them out of the listing.

### mount_9p

NetBSD's 9p client takes a file's owner from the user name in QEMU's
answer, which QEMU leaves empty, and so shows every file as root's. git
then refuses every repository on a Windows drive. QEMU also sends the owner
as a number, which `build/mount_9p/numeric-owner.patch` makes the client
use. NetBSD's git mirror has the source, and `MOUNT_9P_URL` in
`build/common.sh` names the commit, whose files are those of
`NETBSD_VERSION`. `build/mount_9p/sources.sha256` pins them.

`provision.sh` builds it with the compiler and libraries from the sets, so
the builder VM runs in two stages: `sets` makes the file system, installs
the sets and pkgin and builds `mount_9p`, and `guest` installs `guest.tar`,
which `mkimage.sh` makes in between, with `mount_9p` in
`/usr/libexec/netbsd4wsl`. The guest's `init` mounts the shares with it, or
with NetBSD's if it doesn't run.

## Pinned downloads

The build checks each download against a hash pinned in this repository, so
any mirror works. Go checks the modules wsldl needs itself.

| What | Pinned in | To update |
|---|---|---|
| NetBSD's kernel, live image and sets | `NETBSD_VERSION` in `build/common.sh`, and `build/netbsd-VERSION.sha512` | For a new release, copy the lines for the same files from the release's `SHA512` files into a new `build/netbsd-VERSION.sha512`, and run `lock-pkgsrc.sh`. |
| pkgin and the packages it needs | `build/pkgsrc.lock` | `build/lock-pkgsrc.sh` |
| `mount_9p`'s source | `MOUNT_9P_URL` in `build/common.sh`, and `build/mount_9p/sources.sha256` | For a new NetBSD release, a commit with that release's files, and their hashes. |
| Alpine's minirootfs | `ALPINE_VERSION` and `ALPINE_SHA512` in `build/common.sh` | Move the `alpine` image in `BUILD_IMAGE` in `ci.yml` and in `packages.yml` to the same release, with its digest, and the one in the `docker run` command above. Then run `lock-apk.sh`. |
| Alpine's packages | `build/apk-rootfs.lock` and `build/apk-build.lock` | `build/lock-apk.sh`, run on Alpine |
| QEMU's source | `QEMU_VERSION` and `QEMU_SHA512` in `build/common.sh` | Check that the patch in `build/qemu` still applies. |
| wsldl | `WSLDL_VERSION`, `WSLDL_SHA256` and `GOVERSIONINFO_VERSION` in `build/common.sh` | |
| CI's tools | shellcheck and actionlint in `ci.yml`, and the actions' major versions | |

`build/lock-apk.sh` resolves `ALPINE_PACKAGES` and `BUILD_PACKAGES` from
`build/common.sh` again, with Alpine's latest updates, and rewrites both lock
files. Alpine's mirrors delete packages that have been replaced, sooner or
later. Once a pinned one is gone from the mirror and from `$WORK/dl`, the
build stops and says to run `lock-apk.sh`.

`build/lock-pkgsrc.sh` does the same for `PKGSRC_PACKAGES`, from the
`pkg_summary` of pkgsrc's binary packages for `NETBSD_VERSION`, and rewrites
`build/pkgsrc.lock`. It needs wget, gzip and awk. pkgsrc replaces the packages
in that repository as it rebuilds them.

`packages.yml` runs both on the 1st and 15th of each month. When the locks
change, it commits them to the `package-locks` branch, runs CI on that
commit, and pushes it to `main` if CI passes. Its summary lists the new
package builds. If CI fails, the commit stays on `package-locks` and `main`
is left as it was. New installs get the new builds from the next release.
Existing installs can take Alpine's sooner with `apk upgrade`, as the README
says, and pkgsrc's with `pkgin upgrade`. GitHub turns the schedule off in a
public repository that has had no activity for 60 days.

## CI

`ci.yml` runs on every push to a branch, unless it changes only Markdown files
or `LICENSE`:

| Job | What it does |
|---|---|
| `lint` | shellcheck and actionlint |
| `test` | `test/release-notes.sh` |
| `build` | Builds the archives in an Alpine container and uploads them as the `release-windows` artifact, kept for a day. A build with a version also gets QEMU's source tarball. |
| `qemu-release` | On `main`, keeps a `release` build of QEMU cached for release candidates and releases |
| `smoke` | Runs `test/smoke.sh` in the `.wsl`, imported as a container. GitHub's Windows runners can't run WSL 2. |
| `check` | On Windows, checks the `.zip`'s contents, and that the rootfs and `NetBSD.exe --version` report the built version |

The build reuses what it can from GitHub's cache: the downloads, QEMU's
source, NetBSD's files, QEMU and the NetBSD disk. Each is cached under a key
from `build/cache-keys.sh`, a hash of the files and settings it is made from.
A push that changes none of the disk's skips the builder VM. When a script
starts to use another file or setting, add it to `cache-keys.sh`, or CI goes
on using the old build. Only `main` saves to the cache, and branches and tags
restore from it.

A push builds with the `fast` profile. To try the `release` profile before
tagging, run CI by hand with a release candidate's version:

```
gh workflow run ci.yml --ref BRANCH -f version=1.0.0-rc.1
```

## Releases

Pushing a tag runs `release.yml`, which builds through `ci.yml` and publishes
that build. A release is tagged `vX.Y.Z`, a pre-release `vX.Y.Z-alpha.N`,
`vX.Y.Z-beta.N` or `vX.Y.Z-rc.N`. A pre-release build's version ends in
`+COMMIT`. A second `-m` puts a summary at the top of the notes:

```
git tag -a v1.2.0 -m v1.2.0 -m "Summary"
```

`build/release-notes.sh TAG REPO_URL SHA256_FILE...` writes the notes from the
tag's message, the commits and the names in the `.sha256` files. It sorts the
commits by their Conventional Commits type. Commits from before 1.0.0 have no
type and go under other changes, so 1.0.0 needs a summary.

QEMU is under the GPL, so a build with a version also has QEMU's source
tarball in its artifact, which `build/qemu-source.sh` copies there, and the
release publishes it with the archives.

## Conventions

Commits follow
[Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/). A
change to this file is `docs(contributing)`, which the release notes list
under other changes rather than as documentation.

The scripts are POSIX sh. Alpine's run under busybox, and NetBSD's under
NetBSD's sh. Each `# shellcheck disable=` gives its reason after it, as in
`# shellcheck disable=SC2016 # expanded in the guest`.

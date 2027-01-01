<div align="center">

<img src="docs/assets/logo.svg" width="112" alt="">

# NetBSD4wsl

NetBSD 11.1 as a WSL distribution.

[![CI](https://github.com/Mahir007/NetBSD4wsl/actions/workflows/ci.yml/badge.svg)](https://github.com/Mahir007/NetBSD4wsl/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![Platform: Windows 11 x64](https://img.shields.io/badge/platform-Windows%2011%20x64-informational)

</div>

`wsl -d NetBSD` opens a NetBSD shell, and commands, pipes, exit codes and the
working directory pass through as they do for Linux distributions.

![NetBSD in a Windows Terminal tab, after running fastfetch](docs/assets/screenshot.png)

WSL can only run Linux, so the distribution is an Alpine Linux layer that boots
NetBSD's MICROVM kernel under KVM and hands every session to it. NetBSD starts
with the first session and halts a few seconds after the last one ends.

## Install

Downloads are on the
[releases page](https://github.com/Mahir007/NetBSD4wsl/releases). They need:

- Windows 11 on an x64 CPU with AVX2 (x86-64-v3: Intel Core from Haswell on,
  AMD from Excavator on), with virtualization enabled in the firmware
- WSL 2.4.4 or later (`wsl --update`)
- Nested virtualization in WSL, which Windows 11 enables by default

Both downloads hold the same distribution:

| File | |
|---|---|
| `NetBSD-VERSION.wsl` | Install it with `wsl --install --from-file NetBSD-VERSION.wsl`. WSL asks for a user name for NetBSD on the first launch. |
| `NetBSD-VERSION.zip` | Extract it where the distribution should live; its disk is stored in the same folder. Run `NetBSD.exe`. The first run installs the distribution, and the next one asks for the user name. |

`NetBSD.exe` isn't signed, so SmartScreen warns about it. Choose More info,
then Run anyway.

To build from source, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Quick start

```
wsl -d NetBSD              # or NetBSD.exe from the .zip
wsl -d NetBSD uname -a
dir | wsl -d NetBSD wc -l
```

The user you create on first run joins `wheel`. root has no password, so `su`
works, as does `wsl -d NetBSD -u root`. With the `.wsl` install the user is
the default at once. With `NetBSD.exe` it becomes the default after you close
every NetBSD window and NetBSD halts, because WSL restarts the distribution to
apply it.

## Usage

### Packages

pkgin installs pkgsrc's binary packages for the NetBSD version `uname -r`
shows, from cdn.netbsd.org. As root:

```
pkgin install git
```

pkg_add takes packages from the same place, through `PKG_PATH` in
`/etc/pkg_install.conf`. For builds from pkgsrc's source, `/etc/mk.conf` sets
`CLEANDEPENDS=yes`, so `make clean` cleans the dependencies too.

### Windows drives

Windows drives are at `/mnt/c` and so on, as in other distributions. NetBSD
gets the drives that are mounted in the Alpine layer when it starts, so one
mounted later appears the next time NetBSD starts. Their files belong to
the default user, so git works with repositories on them.

### Windows programs

Programs on the Windows PATH run by name, as in WSL:

```
notepad.exe notes.txt
explorer.exe .
cmd.exe /c ver
```

A program named in capitals, such as `HOSTNAME.EXE`, also runs as
`hostname.exe`.

NetBSD cannot execute a `.exe` by its path, so use `winexec` for programs that
are not on the PATH:

```
winexec "/mnt/c/Program Files/App/app.exe" --help
```

A Windows program starts in the current directory when it is under `/mnt` or
in your home directory, and in your home directory otherwise. `wslpath`
translates paths with the same options as in WSL.

### Ports

TCP ports that NetBSD programs listen on are forwarded to Windows `localhost`
within a second or two, including ports open only on `127.0.0.1` or `::1`. A
port that another WSL distribution is using is forwarded once it is free.

NetBSD's ssh server is also on Windows `localhost:22022`, or the next free
port, because NetBSD4wsl logs in through it. It accepts only keys:
NetBSD4wsl's own and those in `~/.ssh/authorized_keys`.

### Graphical programs

X11 programs open on the Windows desktop through WSLg, and PulseAudio programs
play through Windows:

```
xclock &
```

X11's own programs are included, and OpenGL programs run on Mesa's llvmpipe
renderer, on NetBSD's CPUs. For programs from pkgsrc that draw their own
text, install a font:

```
pkgin install dejavu-ttf
```

NetBSD halts a few seconds after the last terminal closes, and takes any
graphical programs with it. Wayland and GPU acceleration are not available.
Frames reach Windows over a network connection, so a full-screen OpenGL
program manages only a few frames per second.

### OpenGL ES and OpenCL

NetBSD's own Mesa has no OpenGL ES libraries. Mesa from pkgsrc adds them, and
also renders with llvmpipe:

```
pkgin install MesaLib
```

OpenCL runs on the CPU with PoCL, which brings LLVM and clang, about 220 MB:

```
pkgin install pocl
```

### Your files from Windows

While you have a NetBSD window open, your NetBSD home directory is at
`\\wsl.localhost\NetBSD\home\USER`. At other times that folder holds only a
note, and nothing can be saved in it. root's home is not shared.

### Environment

Variables named in `WSLENV` reach NetBSD, as do the ones Windows Terminal sets.
`LANG` is `C.UTF-8` unless `WSLENV` brings another. The host name is the
Windows computer name, and the time zone follows Windows'.

### More users

Each NetBSD user needs a matching account in the Alpine layer. To add one:

```
wsl -d NetBSD -u root -e /usr/libexec/netbsd4wsl/adduser NAME
```

An existing NetBSD account keeps its uid. Then `wsl -d NetBSD -u NAME`.

### The Alpine layer

`wsl -d NetBSD -e /bin/sh` opens a shell in Alpine instead of NetBSD, and does
not start NetBSD.

### Settings

`/etc/netbsd4wsl.conf` in the Alpine layer can set these:

| Setting | Default | |
|---|---|---|
| `MAX_MEMORY_MIB` | none | NetBSD gets half of WSL's memory, up to this |
| `MAX_CPUS` | none | NetBSD gets half of WSL's CPUs, up to this |
| `IDLE_HALT_SECONDS` | 5 | How long NetBSD keeps running after the last session ends |
| `NO_FORWARD_PORTS` | 22 | Ports never forwarded to Windows, separated by spaces |

For example:

```
wsl -d NetBSD -u root -e sh -c 'echo MAX_MEMORY_MIB=4096 >> /etc/netbsd4wsl.conf'
```

They apply the next time the distribution starts. WSL stops the distribution
15 seconds after the last session, or after the milliseconds that
`instanceIdleTimeout` in the `[general]` section of
`%USERPROFILE%\.wslconfig` sets. NetBSD needs about 3 seconds to halt, so
keep `IDLE_HALT_SECONDS` well under that.

### Memory and speed

NetBSD gets half of WSL's memory and half of its swap, which `memory` and
`swap` in the `[wsl2]` section of `.wslconfig` set. The swap is a disk that
starts empty at each boot and is deleted when NetBSD halts.

NetBSD keeps files it has read or written in memory, up to all it has, and
the memory stays taken from Windows until NetBSD halts. Lower
`MAX_MEMORY_MIB` if that is too much.

Giving NetBSD more than half of WSL's CPUs makes it slower. With all of
them, disk writes ran 3 times slower and a parallel build took 70% longer.

Files on Windows drives read at about 30 MB/s the first time, and later
reads come from memory. NetBSD's own disk writes at about 130 MB/s.

### Disk

NetBSD has a 64 GB disk, stored as a file that grows as you use it. The file
does not shrink when you delete files in NetBSD, which reuses the space. To
give that space back:

```
wsl -d NetBSD -u root -e /usr/libexec/netbsd4wsl/compact
```

It fills NetBSD's free space with zeros, which QEMU leaves out of the file.
That takes about 20 minutes for 50 GB of free space, and until it finishes
programs in NetBSD can run out of disk space. Windows gets the space back if
the distribution's virtual disk is sparse:
`wsl --manage NetBSD --set-sparse true`.

## Upgrading

`wsl -d NetBSD -e cat /usr/lib/netbsd4wsl/version` shows the installed
release, as does `NetBSD.exe --version` for a `.zip` install.

Download the new release's `.wsl` or `.zip` and close every NetBSD window. In
the folder with the download, run:

```
wsl -d NetBSD -u root -e /usr/libexec/netbsd4wsl/upgrade NetBSD-VERSION.wsl
```

The upgrade replaces the Alpine layer, which holds QEMU and NetBSD's kernel.
It keeps NetBSD's disk, the users and `/etc/netbsd4wsl.conf`. Changes to the
release's own files in the Alpine layer are lost, and packages added there
with apk need adding again. If the upgrade stops before it says `Done.`,
for example because Windows restarted, NetBSD doesn't start until you run
it again.

If the release changes NetBSD4wsl's files in NetBSD, NetBSD installs them the
next time it starts, then restarts with them, which adds a few seconds. They
are `/etc/rc.d/netbsd4wsl`, `/usr/libexec/netbsd4wsl`, `winexec` and
`wslpath` in `/usr/local/bin`, and the lines from
`# Begin NetBSD4wsl's settings` to `# End NetBSD4wsl's settings` in
`/etc/rc.conf`, `/etc/fstab`, `/etc/resolv.conf`, `/etc/sysctl.conf`,
`/etc/pkg_install.conf` and `/etc/ssh/sshd_config`. To change one of those
settings in `rc.conf` or `sysctl.conf`, set it again after the end line. In
`sshd_config`, set it before the begin line, since sshd takes the first value
it reads. For another `PKG_PATH`, set it in the environment, which pkg_add
prefers to `pkg_install.conf`. Lines you add to `fstab` and `resolv.conf` are
kept, but NetBSD4wsl's stay in effect alongside them.

### Updating Alpine

The Alpine layer takes Alpine's updates, security fixes among them, without
waiting for a release:

```
wsl -d NetBSD -u root -e apk -U upgrade
```

QEMU, NetBSD's kernel and NetBSD4wsl's own files come only with a release.

### Updating NetBSD

NetBSD's kernel is in the Alpine layer, so an upgrade brings the release's
kernel. NetBSD's programs are on its disk, and an upgrade leaves them as they
are. When a release moves to a new NetBSD version, the upgrade says so.

Update the programs to the version `uname -r` shows with sysupgrade, which
the NetBSD Guide describes in
[Upgrading NetBSD](https://www.netbsd.org/docs/guide/en/chap-upgrading.html).
As root in NetBSD:

```
pkgin install sysupgrade
sysupgrade -o KERNEL= auto https://cdn.netbsd.org/pub/NetBSD/NetBSD-$(uname -r)/amd64
```

`-o KERNEL=` skips the kernel, since NetBSD does not boot the one on its disk.
Don't update the programs past `uname -r`: they would run on the older kernel.
If a download stops moving, press Ctrl-C and run the same command again. It
carries on where it stopped.

At the end, etcupdate installs the new version of each file in `/etc` that
nobody has changed. Of the files you or NetBSD4wsl changed, it asks about
those the new version changes too: `d` keeps yours, `i` installs the new
version and `m` merges the two. Keep yours for `/etc/master.passwd` and
`/etc/group`, which hold your users. If you install the new version of a file
with NetBSD4wsl's settings in it, run `/usr/libexec/netbsd4wsl/setup` to put
them back.

## Backing up

Close every NetBSD window and wait until NetBSD has halted, which
`wsl -d NetBSD -u root -e /usr/libexec/netbsd4wsl/vmctl status` shows as
`stopped`. Then:

```
wsl --export NetBSD NetBSD-backup.tar
```

`wsl --export` stops the distribution first. A NetBSD that is still running
loses what it wrote in the last few seconds, as with `wsl --shutdown`.

To restore the backup as a new distribution, and make your user its default:

```
wsl --import NetBSD2 C:\WSL\NetBSD2 NetBSD-backup.tar
wsl --manage NetBSD2 --set-default-user NAME
```

## Uninstalling

```
wsl --unregister NetBSD
```

This deletes the distribution, and NetBSD's disk with it. For a `.zip`
install, then delete the folder you extracted it to.

## Troubleshooting

### "NetBSD did not start"

The message shows the last lines of the log. The full logs are in the Alpine
layer:

```
wsl -d NetBSD -e cat /run/netbsd4wsl/monitor.log
wsl -d NetBSD -e cat /run/netbsd4wsl/qemu.log
wsl -d NetBSD -e cat /run/netbsd4wsl/console.log
```

If `wsl -d NetBSD -e ls -l /dev/kvm` finds no `/dev/kvm`, WSL has no nested
virtualization. Check that virtualization is on in the firmware, and that
`%USERPROFILE%\.wslconfig` does not turn it off:

```
[wsl2]
nestedVirtualization=true
```

Then run `wsl --shutdown` and start NetBSD again.

If the log says `this CPU lacks avx2` or other instructions, the CPU is older
than the [requirements](#install) allow, and NetBSD4wsl can't run on it.

### NetBSD boots but logins fail

When NetBSD's ssh server does not answer, for example after a change to
`/etc/rc.conf` or `/etc/ssh/sshd_config`, or when the boot stops for a file
system check, use NetBSD's serial console. It has a login prompt, and root
has no password there either:

```
wsl -d NetBSD -u root -e /usr/libexec/netbsd4wsl/console
```

Ctrl-] detaches and leaves you logged in. Only one console can be attached at
a time. The console starts NetBSD if it is not running and keeps it running
while attached. It does not know the window size, so for full-screen programs
set it, as in `stty rows 40 columns 120`.

Logins work again once the ssh server answers. To restart NetBSD instead, run
`shutdown -h now` on the console and detach when it says it has halted. The
next login starts it.

### Lost changes after `wsl --shutdown`

`wsl --shutdown`, `wsl --terminate NetBSD` and shutting Windows down all stop
NetBSD without warning. The file system journal keeps the disk consistent,
but files written in the last few seconds can be lost. After closing the last
NetBSD window, NetBSD halts on its own within `IDLE_HALT_SECONDS`. The next
start after a stop without warning takes a few seconds longer, for a full file
system check.

### A Windows program says "not found on the Windows PATH"

The list of Windows programs is built from the PATH of the first session after
the distribution starts. Programs installed since then appear the next time it
starts, or after `wsl --terminate NetBSD`.

### An OpenCL program stops with "Operation not supported"

The full message is
`PTHREAD ERROR in pocl_async_callback_init():2643: Operation not supported (45)`.
PoCL starts threads, which on NetBSD works only in a program that loaded
`libpthread` when it started. Link the program with `-pthread`, or run it with
`LD_PRELOAD=/usr/lib/libpthread.so`.

### Reporting a problem

Open an issue with the
[bug report form](https://github.com/Mahir007/NetBSD4wsl/issues/new?template=bug_report.yml).
It asks for the installed release, the output of `wsl --version` and, if
NetBSD did not start or logins fail, the logs above.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) covers building from source, the tests, how
the distribution works inside, CI and releases.

## License

The scripts in this repository are under the MIT license, in `LICENSE`. The
release also contains NetBSD, Alpine Linux, QEMU and wsldl, each under its own
license. QEMU is under the GPL, version 2. Each release has the QEMU source
it was built from, `qemu-VERSION.tar.xz`, and the release's source code has
the patch in `build/qemu/` and the build options in `build/mkqemu.sh`.

NetBSD® is a registered trademark of The NetBSD Foundation, Inc. NetBSD4wsl
is not part of the NetBSD project.

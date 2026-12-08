#!/bin/sh
# Boots the release rootfs and checks NetBSD through the same paths WSL uses,
# except the ones that need Windows. Runs inside the rootfs, imported as a
# container with KVM, with the release's .wsl at /dist for the upgrade:
#   docker import dist/NetBSD-VERSION.wsl netbsd4wsl
#   docker run --rm --device /dev/kvm --device /dev/fuse \
#     --cap-add SYS_ADMIN --security-opt apparmor=unconfined \
#     --tmpfs /mnt/z --tmpfs /mnt/wslg -v "$PWD/test:/test:ro" -v "$PWD/dist:/dist:ro" \
#     netbsd4wsl /bin/sh /test/smoke.sh
# vmctl needs CAP_SYS_ADMIN, and no AppArmor profile, to mount the Windows
# drives where QEMU shares them, and so does this test to stand in for an
# older CPU. sshfs needs /dev/fuse to mount NetBSD homes in Alpine. /mnt/z
# stands in for a drive, /mnt/wslg for the WSLg mounts that the guest must
# not see.
set -u
shell=/usr/libexec/netbsd4wsl/shell
failed=0

# check NAME EXPECTED ACTUAL
check() {
	if [ "$2" = "$3" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1: expected '$2', got '$3'"
		failed=1
	fi
}

# eventually COMMAND: runs COMMAND until it prints something, for up to 10 s.
eventually() {
	_n=0
	while [ "$_n" -lt 20 ]; do
		_out=$(eval "$1" 2>/dev/null)
		[ -z "$_out" ] || { printf '%s\n' "$_out"; return; }
		sleep 0.5
		_n=$((_n + 1))
	done
}

# restart_monitor: starts the monitor, as WSL does when the distribution
# starts, and waits until it lets logins through.
restart_monitor() {
	/usr/libexec/netbsd4wsl/vmctl boot
	_n=0
	while [ "$_n" -lt 50 ] && [ -f /run/netbsd4wsl/failed ]; do
		sleep 0.1
		_n=$((_n + 1))
	done
}

/usr/libexec/netbsd4wsl/vmctl boot
sleep 1
check "waits for a session to boot" stopped "$(/usr/libexec/netbsd4wsl/vmctl status)"

# A copy of /proc/cpuinfo without avx2 stands in for an older CPU.
sed -E 's/ avx2( |$)/\1/' /proc/cpuinfo > /tmp/cpuinfo
mount --bind /tmp/cpuinfo /proc/cpuinfo
check "says when the CPU is too old" yes "$($shell -c true 2>&1 | grep -q 'lacks avx2\.' && echo yes)"
umount /proc/cpuinfo
# The monitor stops when NetBSD cannot boot.
restart_monitor

check "runs commands in NetBSD" NetBSD "$($shell -c 'uname -s')"
check "gets half of WSL's CPUs" "$(( $(nproc) > 1 ? $(nproc) / 2 : 1 ))" "$($shell -c 'sysctl -n hw.ncpu')"
# In 512-byte blocks. With no swap in WSL, NetBSD has none either.
check "swaps to half as much as WSL" \
	"$(awk '/^SwapTotal:/ { print int($2 / 2048) * 2048 }' /proc/meminfo)" \
	"$($shell -c 'swapctl -l' | awk '/^\/dev\// { n += $2 } END { print n + 0 }')"
$shell -c 'exit 7'
check "passes the exit code" 7 "$?"
check "passes stdin" hello "$(echo hello | $shell -c cat)"
check "keeps stderr apart" "" "$($shell -c 'echo oops >&2' 2>/dev/null)"
check "starts in the same directory" /mnt "$(cd /mnt && $shell -c pwd)"
touch /mnt/z/smoke /mnt/wslg/smoke
check "shares the Windows drives" yes "$($shell -c 'test -f /mnt/z/smoke && echo yes')"
# git refuses a repository whose files another user owns. WSL shows the
# files on a Windows drive as the default user's.
touch /mnt/z/owned
chown 1000:1000 /mnt/z/owned
check "shows who owns a file on a Windows drive" "0 1000" \
	"$($shell -c 'stat -f %u /mnt/z/smoke /mnt/z/owned' | xargs)"
check "shares nothing else under /mnt" z "$($shell -c 'ls -A /mnt' | xargs)"
check "keeps the disk for root" 600 "$(stat -c %a /var/lib/netbsd4wsl/root.qcow2)"
check "keeps QEMU's log" yes "$([ -f /run/netbsd4wsl/qemu.log ] && echo yes)"
check "uses the Alpine host name" "$(hostname)" "$($shell -c hostname)"
# The console script needs a terminal, so this checks only the guest's side.
check "has a login prompt on the console" yes \
	"$( (printf '\r'; sleep 1) | timeout 3 nc -U /run/netbsd4wsl/console.sock | grep -q 'login:' && echo yes)"

/usr/libexec/netbsd4wsl/adduser alice >/dev/null
check "maps users with the same uid" "alice 1000" "$(su alice -c 'id -un; id -u' | xargs)"
su alice -c 'sleep 1'
check "mounts a user's NetBSD home in Alpine during a session" alice \
	"$(eventually "grep -q ' /home/alice fuse.sshfs ' /proc/mounts && stat -c %U /home/alice")"
check "calls into Alpine" yes \
	"$(su alice -c '/usr/libexec/netbsd4wsl/hostcall time' | grep -qx '[0-9]*' && echo yes)"
# WSL makes uid 1000 the default user when first-run setup exits with 0, so
# setup must not finish without a user.
printf '\n\n' | /usr/libexec/netbsd4wsl/oobe >/dev/null 2>&1
rc=$?
check "requires a user name at first run" "1 no" \
	"$rc $([ -e /var/lib/netbsd4wsl/oobe-done ] && echo yes || echo no)"
# postfix is one of NetBSD's own accounts, with uid 12.
out=$(printf 'postfix\n' | /usr/libexec/netbsd4wsl/oobe 2>&1)
rc=$?
check "refuses NetBSD's own accounts at first run" "1 yes no" \
	"$rc $(printf '%s\n' "$out" | grep -q "one of NetBSD's or Alpine's own accounts" && echo yes) $(id postfix >/dev/null 2>&1 && echo yes || echo no)"
# Answers as WSL's wslpath does while vmctl has the drives mounted a second
# time for QEMU: it names that mount.
printf '#!/bin/sh\necho /var/lib/netbsd4wsl/drives/z/smoke\n' > /usr/bin/wslpath
chmod 755 /usr/bin/wslpath
check "names Windows drives as the guest sees them" /mnt/z/smoke "$($shell -c 'wslpath -u "Z:\\smoke"')"
rm /usr/bin/wslpath
# A script stands in for a Windows program named in capitals. The monitor
# links the programs on the Windows PATH of a session it sees. Docker's
# tmpfs does not allow running programs until remounted.
mount -o remount,exec /mnt/z
mkdir /mnt/z/win
printf '#!/bin/sh\necho upper\n' > /mnt/z/win/UPPER.EXE
chmod 755 /mnt/z/win/UPPER.EXE
PATH=$PATH:/mnt/z/win $shell -c 'sleep 1'
check "runs a Windows program named in capitals" upper "$(eventually "$shell -c UPPER.EXE")"
check "also by its name in lower case" yes "$($shell -c 'test -x /.wsl/bin/upper.exe && echo yes')"
# Any user can write a session file, with any PATH in it. Only the folders on
# Windows drives count. LATER.EXE shows that the monitor read this one, and
# the session lasts until then, or 30 s.
mkdir /tmp/notwin
printf '#!/bin/sh\necho outside\n' > /tmp/notwin/OUTSIDE.EXE
printf '#!/bin/sh\necho later\n' > /mnt/z/win/LATER.EXE
chmod 755 /tmp/notwin/OUTSIDE.EXE /mnt/z/win/LATER.EXE
# shellcheck disable=SC2016 # expanded by alice's sh
su -s /bin/sh alice -c '
	f=/run/netbsd4wsl/sessions/$$
	echo /tmp/notwin:/mnt/z/win > $f
	n=0
	until [ -e /var/lib/netbsd4wsl/host/bin/LATER.EXE ] || [ $n -ge 150 ]; do
		sleep 0.2
		n=$((n + 1))
	done
	rm $f'
check "takes Windows programs only from Windows drives" "yes no /mnt/z/win" \
	"$([ -e /var/lib/netbsd4wsl/host/bin/LATER.EXE ] && echo yes) $([ -e /var/lib/netbsd4wsl/host/bin/OUTSIDE.EXE ] && echo yes || echo no) $(cat /var/lib/netbsd4wsl/host/winpath)"
# Every process in the guest can read the share, so it holds no private keys.
check "shares only public keys with the guest" "" \
	"$(find /var/lib/netbsd4wsl/host -type f ! -name '*.pub' -path '*/keys/*')"
check "gives each user a key that only they can read" "alice 600 root 600" \
	"$($shell -c 'cd /var/db/netbsd4wsl/keys && stat -f "%Su %Lp" alice root' | xargs)"
$shell -c 'useradd -m smoke'
check "keeps root's key from other users" no \
	"$($shell -c 'su smoke -c "cat /var/db/netbsd4wsl/keys/root" >/dev/null 2>&1 && echo yes || echo no')"
check "keeps hostcall's socket from other users" no \
	"$($shell -c 'su smoke -c "ls /var/db/netbsd4wsl/ctl/root" >/dev/null 2>&1 && echo yes || echo no')"

# Each side's ssh accepts only the other's own host key. NetBSD's comes from
# its console, where init prints it before anything a user put on the disk
# can run.
check "takes NetBSD's host key from its console" \
	"$($shell -c 'ssh-keygen -y -f /etc/ssh/ssh_host_ed25519_key' | cut -d ' ' -f 2)" \
	"$(cut -d ' ' -f 3 /run/netbsd4wsl/known_hosts)"
check "prints the host key before cron starts" yes \
	"$(tr -d '\r' < /run/netbsd4wsl/console.log | awk '
		/netbsd4wsl-host-key / && !k { k = NR }
		/^Starting cron\.$/ && !c { c = NR }
		END { if (k && c && k < c) print "yes" }')"
cp /run/netbsd4wsl/known_hosts /tmp/known_hosts
ssh-keygen -q -t ed25519 -N '' -f /tmp/other-key
echo "netbsd $(cut -d ' ' -f 1,2 /tmp/other-key.pub)" > /run/netbsd4wsl/known_hosts
check "refuses another host key for NetBSD" yes \
	"$($shell -c true 2>&1 | grep -q 'Host key verification failed' && echo yes)"
cp /tmp/known_hosts /run/netbsd4wsl/known_hosts
check "gives NetBSD Alpine's host key" \
	"$(ssh-keygen -y -f /var/lib/netbsd4wsl/ssh_host_ed25519_key | cut -d ' ' -f 2)" \
	"$($shell -c "cut -d ' ' -f 3 /.wsl/known_hosts")"
# Windows reaches NetBSD's sshd through QEMU's forward too. NetBSD's
# sshd -T keeps the options' capitals.
check "takes only keys at NetBSD's ssh server" \
	"KbdInteractiveAuthentication no PasswordAuthentication no" \
	"$($shell -c 'sshd -T' | grep -E '^(KbdInteractiveAuthentication|PasswordAuthentication) ' | sort | xargs)"

$shell -c 'nohup sh -c "echo forwarded | nc -N -l 8123" >/dev/null 2>&1 &'
check "forwards listening ports" forwarded "$(eventually 'timeout 2 nc 127.0.0.1 8123 </dev/null')"
$shell -c 'nohup sh -c "echo local | nc -N -l 127.0.0.1 8124" >/dev/null 2>&1 &'
check "forwards ports open only on localhost" local "$(eventually 'timeout 2 nc 127.0.0.1 8124 </dev/null')"

check "has X11 programs on the PATH" /usr/X11R7/bin/xterm "$($shell -c 'command -v xterm')"
check "has Mesa's software renderer" yes "$($shell -c 'test -e /usr/X11R7/lib/modules/dri/swrast_dri.so && echo yes')"
# shellcheck disable=SC2016 # expanded in the guest
check "sets LANG" C.UTF-8 "$($shell -c 'echo $LANG')"
check "describes the machine as WSL" "Windows Subsystem for Linux - NetBSD" \
	"$($shell -c 'sysctl -n machdep.dmi.system-product')"
# shellcheck disable=SC2016 # expanded in the guest
check "has CA certificates" yes "$($shell -c 'test -n "$(ls /etc/openssl/certs)" && echo yes')"
check "has pkgin" pkgin "$($shell -c 'pkgin -v' | cut -d ' ' -f 1)"
# shellcheck disable=SC2016 # pkgin expands these
check "takes packages for the running NetBSD version" \
	'https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$arch/$osrelease/All' \
	"$($shell -c 'grep -v "^#" /usr/pkg/etc/pkgin/repositories.conf')"
check "points pkg_add at the same packages" \
	"https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/x86_64/$($shell -c 'uname -r')/All" \
	"$($shell -c 'pkg_admin config-var PKG_PATH')"
# pkgsrc reads /etc/mk.conf through bsd.own.mk.
check "sets CLEANDEPENDS for pkgsrc" yes \
	"$($shell -c 'make -f /usr/share/mk/bsd.own.mk -V CLEANDEPENDS')"

# etcupdate, which sysupgrade runs with -a, installs a new version of a stock
# file without asking when the file's md5 line matches the one kept in
# /var/etcupdate. A file NetBSD4wsl changed no longer matches.
# shellcheck disable=SC2016 # expanded in the guest
check "keeps etcupdate's sums of the stock files" "yes no" \
	"$($shell -c 'for f in /etc/services /etc/rc.conf; do
		[ "$(md5 $f)" = "$(cat /var/etcupdate$f)" ] && echo yes || echo no
	done' | xargs)"
# A new etc set with a changed /etc/services. Nothing answers etcupdate, so
# it would leave the file alone if it asked.
# shellcheck disable=SC2016 # expanded in the guest
timeout 120 $shell -c '
	n=/tmp/newetc
	rm -rf $n /tmp/etcupdate-temp
	mkdir -p $n/etc/mtree
	cp -p /etc/mtree/set.etc $n/etc/mtree/
	cp -p /etc/services $n/etc/
	echo "# from a newer release" >> $n/etc/services
	tar -C $n -czf /tmp/newetc.tgz .
	etcupdate -a -l -s /tmp/newetc.tgz -t /tmp/etcupdate-temp </dev/null' >/dev/null 2>&1
check "updates a stock file in /etc without asking" "# from a newer release" \
	"$($shell -c 'tail -n 1 /etc/services')"

# Stands in for WSLg's X server: whatever listens on its socket gets the relay.
mkdir -p /tmp/.X11-unix
(echo relayed | nc -N -l -U /tmp/.X11-unix/X0) &
n=0
until [ -S /tmp/.X11-unix/X0 ] || [ "$n" -gt 20 ]; do sleep 0.1; n=$((n + 1)); done
# shellcheck disable=SC2016 # expanded in the guest
check "sets DISPLAY when WSLg is there" 10.0.2.100:0 "$($shell -c 'echo $DISPLAY')"
check "relays WSLg's X socket" relayed "$($shell -c 'timeout 5 nc -N 10.0.2.100 6000 </dev/null')"

# A zombie's directory in /proc stands in for a Windows folder with a link
# that can be stat'd but not read, such as a junction to a volume. Its cwd,
# root and exe are such links, and mountinfo comes after them in the
# listing. /mnt/y is shared from the next boot on. The zombie's parent is a
# sleep that never reaps it.
# shellcheck disable=SC2016 # expanded by that sh
sh -c 'sleep 1 & echo $! > /tmp/zombie; exec sleep 600' &
n=0
until grep -qs '^State:[[:space:]]*Z' "/proc/$(cat /tmp/zombie 2>/dev/null)/status" || [ "$n" -gt 50 ]; do
	sleep 0.1
	n=$((n + 1))
done
mkdir -p /mnt/y
mount --bind "/proc/$(cat /tmp/zombie)" /mnt/y

# WSL writes the time zone it takes from Windows to /etc/timezone, if the
# zone's file is there for it to link /etc/localtime to.
check "has the time zones WSL needs" yes "$([ -f /usr/share/zoneinfo/Asia/Tokyo ] && echo yes)"
echo Asia/Tokyo > /etc/timezone

# Makes NetBSD's files look like an older release's. The next boot installs
# this release's again.
$shell -c '
	echo old > /var/db/netbsd4wsl/guest
	echo "# changed" >> /usr/local/bin/wslpath
	touch /usr/libexec/netbsd4wsl/dropped
	echo ./usr/libexec/netbsd4wsl/dropped >> /var/db/netbsd4wsl/files
	LC_ALL=C sort -o /var/db/netbsd4wsl/files /var/db/netbsd4wsl/files
	sed -i "/^no_swap=YES$/d" /etc/rc.conf
	echo "# mine" >> /etc/rc.conf'

check "keeps the monitor running through short sessions" yes \
	"$(kill -0 "$(cat /run/netbsd4wsl/monitor.pid)" 2>/dev/null && echo yes)"
# No sessions are left, so the monitor halts the guest.
n=0
while [ "$n" -lt 60 ] && /usr/libexec/netbsd4wsl/vmctl status >/dev/null; do
	sleep 0.5
	n=$((n + 1))
done
check "halts when idle" yes \
	"$(grep -q 'operating system has halted' /run/netbsd4wsl/console.log && echo yes)"
check "removes the swap disk" no "$([ -e /var/lib/netbsd4wsl/swap ] && echo yes || echo no)"
# What Windows shows at \\wsl.localhost\NetBSD\home\alice now.
check "leaves a read-only note in the Alpine home" "root 555 yes" \
	"$(stat -c '%U %a' /home/alice) $([ -f '/home/alice/NetBSD is not running.txt' ] && echo yes)"
check "boots again for a new session" NetBSD "$($shell -c 'uname -s')"
check "finds the disk clean after the halt" yes \
	"$(grep -q 'file system is clean' /run/netbsd4wsl/console.log && echo yes)"
check "lists a folder past a link it cannot read" yes \
	"$($shell -c 'ls /mnt/y' | grep -qx mountinfo && echo yes)"
check "takes the time zone from Windows" JST "$($shell -c 'date +%Z')"

check "updates NetBSD's files at boot" yes \
	"$(grep -q "updating NetBSD's files" /run/netbsd4wsl/monitor.log && echo yes)"
check "marks NetBSD's files as this release's" "$(sha256sum /usr/lib/netbsd4wsl/guest.tar | cut -d' ' -f1)" \
	"$($shell -c 'cat /var/db/netbsd4wsl/guest')"
check "puts back changed files" 0 "$($shell -c 'grep -c changed /usr/local/bin/wslpath')"
check "removes files the release dropped" no \
	"$($shell -c 'test -e /usr/libexec/netbsd4wsl/dropped && echo yes || echo no')"
check "puts back its settings" 1 "$($shell -c 'grep -c "^no_swap=YES$" /etc/rc.conf')"
check "keeps the user's settings" "# mine" "$($shell -c 'tail -n 1 /etc/rc.conf')"

# The guest's watch asks for the time zone every 30 seconds. This asks now,
# as it does, rather than wait.
echo Asia/Kolkata > /etc/timezone
# shellcheck disable=SC2016 # expanded in the guest
$shell -c '/usr/libexec/netbsd4wsl/timezone "$(/usr/libexec/netbsd4wsl/hostcall timezone)"'
check "takes a new time zone from Windows" IST "$($shell -c 'date +%Z')"

# Upgrades to the same release, which CI mounts at /dist. They stop NetBSD
# and replace the Alpine layer.
for release in /dist/*.wsl; do :; done
$shell -c 'echo kept > /var/tmp/upgrade-test'
echo '# kept' >> /etc/netbsd4wsl.conf
touch /usr/lib/netbsd4wsl/dropped
echo usr/lib/netbsd4wsl/dropped >> /usr/lib/netbsd4wsl/files
LC_ALL=C sort -o /usr/lib/netbsd4wsl/files /usr/lib/netbsd4wsl/files
# The new monitor starts a new log.
cp /run/netbsd4wsl/monitor.log /tmp/monitor-before-upgrade.log
/usr/libexec/netbsd4wsl/upgrade "$release" > /tmp/upgrade.log 2>&1
rc=$?
check "upgrades" 0 "$rc"
[ "$rc" = 0 ] || sed 's/^/  /' /tmp/upgrade.log
check "keeps the users after an upgrade" "alice 1000" "$(su alice -c 'id -un; id -u' | xargs)"
check "keeps NetBSD's disk after an upgrade" kept "$($shell -c 'cat /var/tmp/upgrade-test')"
check "keeps the settings after an upgrade" "# kept" "$(tail -n 1 /etc/netbsd4wsl.conf)"
check "removes files the release dropped from Alpine" no \
	"$([ -e /usr/lib/netbsd4wsl/dropped ] && echo yes || echo no)"

# WSL can stop the distribution partway through an upgrade. A tar in PATH,
# standing in for the real one, ends this upgrade once the extraction has
# replaced /usr/bin/ssh, which comes after /bin and /etc. It runs busybox
# by its own name, since the extraction replaces the links to it.
mkdir -p /tmp/stop-upgrade
cat > /tmp/stop-upgrade/tar <<'EOF'
#!/bin/sh
case " $* " in *" -C / "*) ;; *) exec /bin/busybox tar "$@" ;; esac
# The release's ssh has the archive's time.
/bin/busybox touch -t 200001010000 /usr/bin/ssh
was=$(/bin/busybox stat -c %Y /usr/bin/ssh)
# A background job's stdin is /dev/null, so the archive comes in on 3.
exec 3<&0
/bin/busybox tar "$@" <&3 3<&- &
while [ "$(/bin/busybox stat -c %Y /usr/bin/ssh 2>/dev/null)" = "$was" ]; do
	kill -0 $! 2>/dev/null || exit 1
	/bin/busybox sleep 0.1
done
kill -9 "$PPID" $!
EOF
chmod 755 /tmp/stop-upgrade/tar
PATH=/tmp/stop-upgrade:$PATH /usr/libexec/netbsd4wsl/upgrade "$release" > /tmp/upgrade-stopped.log 2>&1
check "stops an upgrade partway for the test" 137 "$?"
check "keeps the users when an upgrade stops partway" "alice alice alice" \
	"$(for f in passwd shadow group; do grep -o '^alice:' "/etc/$f" | tr -d :; done | xargs)"
check "keeps busybox's commands when an upgrade stops partway" yes \
	"$(/bin/sh -c 'cat /dev/null && echo yes' 2>/dev/null)"
restart_monitor
check "says when an upgrade did not finish" yes \
	"$($shell -c true 2>&1 | grep -q 'did not finish' && echo yes)"
/usr/libexec/netbsd4wsl/upgrade "$release" > /tmp/upgrade-again.log 2>&1
rc=$?
check "finishes an upgrade that stopped partway" 0 "$rc"
[ "$rc" = 0 ] || sed 's/^/  /' /tmp/upgrade-again.log
check "starts NetBSD after that" kept "$($shell -c 'cat /var/tmp/upgrade-test')"

if [ "$failed" != 0 ]; then
	for f in /tmp/monitor-before-upgrade.log /run/netbsd4wsl/monitor.log /run/netbsd4wsl/qemu.log; do
		echo "$f:"
		sed 's/^/  /' "$f" 2>/dev/null
	done
fi
exit "$failed"

#!/usr/bin/env bash
# Real ARM64 chroot test; runs only on the disposable CI runner as root.
# Test passwords and accounts never enter the shipped filesystem.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
if [[ ${1:-} != --isolated ]]; then
 [[ $# == 1 && $EUID == 0 ]] || { echo 'Usage: sudo test-image-account.sh IMAGE_ROOT'; exit 1; }
 fixture=$(mktemp -d); trap 'rm -rf -- "$fixture"' EXIT
 cp -a --reflink=auto "$1/." "$fixture/"
 unshare --mount --pid --fork bash "$0" --isolated "$fixture" "$repo"
 exit
fi
fixture=$2; repo=$3
mount --make-rprivate /
mkdir -p "$fixture"/{proc,dev,run}
mount -t proc proc "$fixture/proc"
mount -t tmpfs -o mode=755 tmpfs "$fixture/dev"
mount -t tmpfs -o mode=755 tmpfs "$fixture/run"
mkdir -p "$fixture/dev/pts"
# Allocate a private devpts instance; the Python harness opens this exact ptmx.
mount -t devpts -o newinstance,ptmxmode=0666,mode=0620,gid=5 devpts "$fixture/dev/pts"
ln -s pts/ptmx "$fixture/dev/ptmx"
mknod -m 666 "$fixture/dev/null" c 1 3
mknod -m 666 "$fixture/dev/zero" c 1 5
mknod -m 666 "$fixture/dev/random" c 1 8
mknod -m 666 "$fixture/dev/urandom" c 1 9
mknod -m 666 "$fixture/dev/tty" c 5 0
ln -s /proc/self/fd "$fixture/dev/fd"
for n in 0 1 2; do
  case $n in 0) name=stdin;; 1) name=stdout;; 2) name=stderr;; esac
  ln -s "/proc/self/fd/$n" "$fixture/dev/$name"
done
# Resolve the CI hostname inside this disposable copy (not the shipped image).
printf '\n127.0.1.1 %s\n' "$(hostname)" >> "$fixture/etc/hosts"
# All mutations below are against the copy, not the real runner or source image.
chroot "$fixture" /bin/bash -ec '
  printf "user:BorzuxFixtureOnly-92!\n" | chpasswd
  install -d -m 0700 /var/lib/borzux-account
  printf "fixtureuser\n" > /var/lib/borzux-account/pending
  chmod 0600 /var/lib/borzux-account/pending
  printf "keep me\n" > /home/user/borzux-test-marker
  chown 1000:1000 /home/user/borzux-test-marker
  /bin/bash /usr/share/borzux/primary-migrate.sh
  test "$(id -u fixtureuser)" = 1000
  test "$(id -g fixtureuser)" = 1000
  for g in sudo audio video input users; do id -nG fixtureuser | tr " " "\n" | grep -Fxq "$g"; done
  ! getent passwd user
  test ! -e /home/user
  grep -Fxq "keep me" /home/fixtureuser/borzux-test-marker
  test "$(stat -c %u /home/fixtureuser/borzux-test-marker)" = 1000
  test -f /var/lib/borzux-account/completed
  test ! -e /etc/sudoers.d/kw-user
  visudo -c
  sudo -l -U fixtureuser
  /usr/sbin/adduser --disabled-password --comment "" secondfixture
  test -d /home/secondfixture
  test "$(id -u secondfixture)" -gt 1000
  if id -nG secondfixture | tr " " "\n" | grep -Fxq sudo; then exit 1; fi
  /usr/local/bin/borzux-users --list | grep -E "^secondfixture[[:space:]]"
  command -v su
  test -x /usr/bin/passwd
'
# sudo must reject both noninteractive and incorrect passwords; it must accept the right one.
if chroot "$fixture" /usr/sbin/runuser -u fixtureuser -- sudo -k -n true; then echo 'Unexpected passwordless sudo'; exit 1; fi
if printf 'wrong-fixture-password\n' | chroot "$fixture" /usr/sbin/runuser -u fixtureuser -- sudo -k -S -p '' true; then echo 'Incorrect sudo password accepted'; exit 1; fi
printf 'BorzuxFixtureOnly-92!\n' | chroot "$fixture" /usr/sbin/runuser -u fixtureuser -- sudo -k -S -p '' true
# Real renamed account session, forced C input must get UTF-8 before Zsh prompt.
[[ $(chroot "$fixture" /usr/sbin/runuser -u fixtureuser -- /usr/bin/env LC_ALL=C /usr/bin/zsh -c 'locale charmap') == UTF-8 ]]
python3 "$repo/tests/test-login-pty.py" "$fixture"
echo 'Actual ARM64 image account rename, group and home preservation, sudo authentication and PAM login tests passed.'

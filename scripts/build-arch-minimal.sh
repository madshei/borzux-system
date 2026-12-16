#!/usr/bin/env bash
set -euo pipefail
id=$1
# A private PID namespace per chroot invocation reaps all helper daemons
# when its foreground command exits. Never kill arbitrary runner processes.
guest() {
 unshare --mount --pid --fork --kill-child --mount-proc="$root/proc" -- chroot "$root" "$@"
}
test "$id" = archlinux
work=$(mktemp -d)
root="$work/root"
cleanup(){
 if mountpoint -q "$root"; then
  umount -R "$root" || return 1
 fi
 rm -rf "$work"
}
trap cleanup EXIT
root="$work/root"
mkdir -p "$root" qualified
# Inputs are pinned CI ZIPs; manifest checks archive identity before extraction.
python3 - "$id" <<'PY'
import json, hashlib, pathlib, sys
d=sys.argv[1]
m=json.loads(pathlib.Path("intake/manifest.json").read_text())
assert m["distro"]==d and m["architecture"]=="arm64"
assert m["signature_verified"] is True
p=pathlib.Path("intake")/m["file"]
assert p.parent==pathlib.Path("intake") and p.name==m["file"]
with p.open("rb") as f: assert hashlib.file_digest(f,"sha256").hexdigest()==m["sha256"]
assert p.stat().st_size==m["size"]
PY
archive=$(python3 -c 'import json; print(json.load(open("intake/manifest.json"))["file"])')
tar --xattrs --xattrs-include="*" --numeric-owner --same-owner -xpf "intake/$archive" -C "$root"
# Build on an isolated native ARM64 runner. Preserve distro package sources.
mount --bind "$root" "$root"
mount --make-private "$root"
mkdir -p "$root/dev" "$root/proc" "$root/sys" "$root/run" "$root/var/cache/pacman/pkg"
mount --rbind /dev "$root/dev"
mount --make-rslave "$root/dev"
mount -t proc proc "$root/proc"
mount -t sysfs -o ro,nosuid,nodev,noexec sysfs "$root/sys"
mount -t tmpfs -o mode=755,nosuid,nodev tmpfs "$root/run"
# libalpm needs an actual root mount in the chroot mount table.
guest findmnt -T /var/cache/pacman/pkg
guest df -h /var/cache/pacman/pkg
test "$(df -Pk "$root/var/cache/pacman/pkg" | tail -1 | awk '{print $4}')" -ge 4194304
guest /bin/sh -ec 'test -c /dev/null; test -c /dev/urandom; command -v pacman; command -v gpg'
rm -f "$root/etc/resolv.conf"
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
# Signed upstream archive is a bootstrap environment only, not the output image.
# Install an explicit minimal package closure into a fresh filesystem using
# the upstream pacman configuration and verified package signatures.
du -sbx "$root" | tee qualified/bootstrap-bytes.txt
guest /bin/bash -ec '
 pacman-key --init
 pacman-key --populate archlinuxarm
 pacman -Syu --noconfirm --needed archlinuxarm-keyring
 mkdir -p /bx-minimal/{etc,var/lib/pacman,var/cache/pacman/pkg,dev,proc,sys,run,tmp}
 mount --rbind /dev /bx-minimal/dev
 mount -t proc proc /bx-minimal/proc
 mount -t sysfs -o ro,nosuid,nodev,noexec sysfs /bx-minimal/sys
 cp -a /etc/pacman.conf /bx-minimal/etc/
 mkdir -p /bx-minimal/etc/pacman.d
 cp -a /etc/pacman.d/mirrorlist /bx-minimal/etc/pacman.d/
 cp -L /etc/resolv.conf /bx-minimal/etc/resolv.conf
 pacman --root /bx-minimal --dbpath /bx-minimal/var/lib/pacman --cachedir /bx-minimal/var/cache/pacman/pkg --gpgdir /etc/pacman.d/gnupg --config /etc/pacman.conf -Syu --noconfirm --needed filesystem glibc bash coreutils grep sed gawk findutils diffutils tar gzip xz zstd pacman archlinuxarm-keyring ca-certificates sudo shadow util-linux procps-ng iproute2 iputils curl less
 pacman --root /bx-minimal --dbpath /bx-minimal/var/lib/pacman -Dk
 pacman --root /bx-minimal --dbpath /bx-minimal/var/lib/pacman -Q > /bx-minimal/installed-packages.txt
 rm -f /bx-minimal/var/cache/pacman/pkg/*
 gpgconf --homedir /etc/pacman.d/gnupg --kill all
 umount -R /bx-minimal/dev
 umount /bx-minimal/proc /bx-minimal/sys
'
# The shared /run tmpfs is intentionally not used for the final copy:
# create a persistent staging directory outside the guest mounts.
# Replace the bootstrap with the fresh package closure; no inherited user data.
umount -R "$root"
mv "$root/bx-minimal" "$work/minimal"
mv "$root" "$work/bootstrap"
mv "$work/minimal" "$root"
mv "$root/installed-packages.txt" qualified/installed-packages.txt
mount --bind "$root" "$root"
mount --make-private "$root"
mkdir -p "$root/dev" "$root/proc" "$root/sys" "$root/run"
mount --rbind /dev "$root/dev"
mount --make-rslave "$root/dev"
mount -t proc proc "$root/proc"
mount -t sysfs -o ro,nosuid,nodev,noexec sysfs "$root/sys"
mount -t tmpfs -o mode=755,nosuid,nodev tmpfs "$root/run"
guest /bin/bash -ec 'pacman-key --init; pacman-key --populate archlinuxarm; pacman -Dk; pacman -Qk pacman bash glibc sudo archlinuxarm-keyring; test -x /usr/bin/setsid; test -x /usr/bin/getent'
# Only disposable repository metadata and logs, not the installed package DB.
rm -f "$root"/var/lib/pacman/sync/*.db "$root"/var/lib/pacman/sync/*.db.sig "$root"/var/lib/pacman/sync/*.files "$root"/var/lib/pacman/sync/*.files.sig
rm -f "$root/var/log/pacman.log"
rm -f "$root/etc/resolv.conf"
touch "$root/etc/resolv.conf"
# Reuse licensed PID1 and shutdown adapters from the pinned kernel source.
mkdir -p "$root/usr/local/sbin" "$root/usr/lib" "$root/data" "$root/run" "$root/tmp" "$root/dev" "$root/proc" "$root/sys"
for name in kw-init poweroff reboot halt; do
 install -m 755 "sdk/guest/distro/debian/rootfs/usr/local/sbin/$name" "$root/usr/local/sbin/$name"
done
printf '%s\n' "$id" > "$root/usr/lib/kw-distro"
printf '%s-%s\n' "$id" "$(sha256sum "intake/$archive" | cut -c1-16)" > "$root/usr/lib/kw-image"
printf 'borzux\n' > "$root/etc/hostname"
# OCI exports may lack the container runtime's generated hosts file.
if [ ! -f "$root/etc/hosts" ]; then printf '127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n' > "$root/etc/hosts"; fi
if ! awk '$1 ~ /^127\./ {for(i=2;i<=NF;i++) if($i=="borzux") found=1} END{exit !found}' "$root/etc/hosts"; then printf '\n127.0.1.1 borzux\n' >> "$root/etc/hosts"; fi
# Qualification account only; not a production authentication policy.
if ! guest getent passwd 1000 >/dev/null; then
 guest useradd -m -u 1000 -s /bin/bash borzux
fi
user=$(guest getent passwd 1000 | cut -d: -f1)
mkdir -p "$root/etc/sudoers.d"
# Make the sudo drop-in effective even on an upstream minimal configuration.
if ! grep -Eq '^[[:space:]]*(@includedir|#includedir)[[:space:]]+/etc/sudoers.d' "$root/etc/sudoers"; then printf '\n@includedir /etc/sudoers.d\n' >> "$root/etc/sudoers"; fi
printf 'Defaults secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\n%s ALL=(ALL) NOPASSWD: ALL\n' "$user" > "$root/etc/sudoers.d/borzux-ci"
chmod 440 "$root/etc/sudoers.d/borzux-ci"
guest /usr/bin/visudo -c
guest getent hosts borzux
# Validate the actual privileged command lookup without executing shutdown on the builder.
guest su -s /bin/sh "$user" -c 'sudo -n /bin/sh -ec "test \$(command -v poweroff) = /usr/local/sbin/poweroff; test -x /usr/local/sbin/poweroff"'
guest /bin/bash -ec 'LC_ALL=C pacman -Qi' > qualified/packages-after-minimal.txt
du -x -B1 -d 2 "$root/usr" | sort -nr | sed -n '1,80p' > qualified/directories-after-minimal.txt
umount -R "$root"
mkfs.erofs -z lz4hc,12 -L kwroot "qualified/$id.erofs" "$root"
fsck.erofs "qualified/$id.erofs"
stat -c "%s" "qualified/$id.erofs" | tee qualified/image-bytes.txt
du -sbx "$root" | tee qualified/rootfs-after.txt
guest pacman -Q > qualified/packages.txt
if grep -Eq '^linux-aarch64 |^linux-firmware([ -])' qualified/packages.txt; then echo "Unexpected hardware package retained"; exit 1; fi
cp intake/manifest.json qualified/source-manifest.json
sha256sum "qualified/$id.erofs" > qualified/SHA256SUMS

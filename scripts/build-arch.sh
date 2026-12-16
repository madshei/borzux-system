#!/usr/bin/env bash
set -euo pipefail
id=$1
test "$id" = archlinux
work=$(mktemp -d)
root="$work/root"
cleanup(){
 if mountpoint -q "$root"; then
  chroot "$root" /usr/bin/gpgconf --homedir /etc/pacman.d/gnupg --kill all || true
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
chroot "$root" findmnt -T /var/cache/pacman/pkg
chroot "$root" df -h /var/cache/pacman/pkg
test "$(df -Pk "$root/var/cache/pacman/pkg" | tail -1 | awk '{print $4}')" -ge 4194304
chroot "$root" /bin/sh -ec 'test -c /dev/null; test -c /dev/urandom; command -v pacman; command -v gpg'
rm -f "$root/etc/resolv.conf"
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
# The virtual machine boots the host-provided Borzux kernel, not an Arch hardware kernel.
# Remove only explicitly selected hardware packages through libalpm, preserving dependency checks.
# Do not use -Rdd, manual deletion of package-owned files, or disable signatures.
du -sbx "$root" | tee qualified/rootfs-before.txt
chroot "$root" /bin/bash -ec '
  mapfile -t hardware < <(pacman -Qq | grep -E "^(linux-aarch64(-headers)?|linux-firmware(-[a-z0-9-]+)?|mkinitcpio(-busybox)?)$" || true)
  if (( ${#hardware[@]} )); then
    printf "Removing hardware-only packages: %s\n" "${hardware[*]}"
    pacman -R --noconfirm "${hardware[@]}"
  fi
  pacman -Dk
'
# Arch uses a full synchronized upgrade, never a partial upgrade.
chroot "$root" /bin/bash -ec 'pacman-key --init; pacman-key --populate archlinuxarm; pacman -Syu --noconfirm --needed archlinuxarm-keyring bash sudo shadow util-linux ca-certificates procps-ng iproute2 iputils; pacman -Qk pacman; pacman -Scc --noconfirm'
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
if ! chroot "$root" getent passwd 1000 >/dev/null; then
 chroot "$root" useradd -m -u 1000 -s /bin/bash borzux
fi
user=$(chroot "$root" getent passwd 1000 | cut -d: -f1)
mkdir -p "$root/etc/sudoers.d"
# Make the sudo drop-in effective even on an upstream minimal configuration.
if ! grep -Eq '^[[:space:]]*(@includedir|#includedir)[[:space:]]+/etc/sudoers.d' "$root/etc/sudoers"; then printf '\n@includedir /etc/sudoers.d\n' >> "$root/etc/sudoers"; fi
printf 'Defaults secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\n%s ALL=(ALL) NOPASSWD: ALL\n' "$user" > "$root/etc/sudoers.d/borzux-ci"
chmod 440 "$root/etc/sudoers.d/borzux-ci"
chroot "$root" /usr/bin/visudo -c
chroot "$root" getent hosts borzux
# Validate the actual privileged command lookup without executing shutdown on the builder.
chroot "$root" su -s /bin/sh "$user" -c 'sudo -n /bin/sh -ec "test \$(command -v poweroff) = /usr/local/sbin/poweroff; test -x /usr/local/sbin/poweroff"'
chroot "$root" /usr/bin/gpgconf --homedir /etc/pacman.d/gnupg --kill all
umount -R "$root"
mkfs.erofs -z lz4hc,12 -L kwroot "qualified/$id.erofs" "$root"
fsck.erofs "qualified/$id.erofs"
stat -c "%s" "qualified/$id.erofs" | tee qualified/image-bytes.txt
du -sbx "$root" | tee qualified/rootfs-after.txt
chroot "$root" pacman -Q > qualified/packages.txt
if grep -Eq '^linux-aarch64 |^linux-firmware([ -])' qualified/packages.txt; then echo "Unexpected hardware package retained"; exit 1; fi
cp intake/manifest.json qualified/source-manifest.json
sha256sum "qualified/$id.erofs" > qualified/SHA256SUMS

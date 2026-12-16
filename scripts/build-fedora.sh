#!/usr/bin/env bash
set -euo pipefail
id=$1
test "$id" = fedora
guest(){ unshare --mount --pid --fork --kill-child --mount-proc="$root/proc" -- chroot "$root" "$@"; }
work=$(mktemp -d)
cleanup(){
 if mountpoint -q "$root"; then umount -R "$root" || return 1; fi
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
p=pathlib.Path("intake")/(d+"-arm64.tar")
with p.open("rb") as f: assert hashlib.file_digest(f,"sha256").hexdigest()==m["sha256"]
assert p.stat().st_size==m["size"]
PY
tar --numeric-owner --same-owner -xpf "intake/$id-arm64.tar" -C "$root"
# Build on an isolated native ARM64 runner. Preserve distro package sources.
mount --bind "$root" "$root"
mount --make-private "$root"
mkdir -p "$root/dev" "$root/proc" "$root/sys" "$root/run"
mount --rbind /dev "$root/dev"
mount --make-rslave "$root/dev"
mount -t proc proc "$root/proc"
mount -t sysfs -o ro,nosuid,nodev,noexec sysfs "$root/sys"
mount -t tmpfs -o mode=755,nosuid,nodev tmpfs "$root/run"
rm -f "$root/etc/resolv.conf"
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
guest /bin/sh -ec 'test -c /dev/null; command -v rpm; command -v dnf || command -v microdnf'
guest /bin/sh -exc '
 if command -v dnf >/dev/null; then pm=dnf; else pm=microdnf; fi
 "$pm" -y --setopt=install_weak_deps=False install dnf bash sudo shadow-utils util-linux ca-certificates coreutils procps-ng iproute iputils curl
 dnf -y --setopt=install_weak_deps=False upgrade --refresh
 dnf clean all
 rpm -q dnf5 bash sudo shadow-utils util-linux ca-certificates
 command -v setsid
 rpm -qa | sort
' 2>&1 | tee qualified/build-transactions.log
guest rpm -qa > qualified/packages.txt
rm -f "$root/etc/resolv.conf"
touch "$root/etc/resolv.conf"
# Reuse licensed PID1 and shutdown adapters from the pinned kernel source.
mkdir -p "$root/usr/local/sbin" "$root/usr/lib" "$root/data" "$root/run" "$root/tmp" "$root/dev" "$root/proc" "$root/sys"
for name in kw-init poweroff reboot halt; do
 install -m 755 "sdk/guest/distro/debian/rootfs/usr/local/sbin/$name" "$root/usr/local/sbin/$name"
done
printf '%s\n' "$id" > "$root/usr/lib/kw-distro"
printf '%s-%s\n' "$id" "$(sha256sum "intake/$id-arm64.tar" | cut -c1-16)" > "$root/usr/lib/kw-image"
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
printf 'Defaults secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\n%s ALL=(ALL) NOPASSWD: ALL\n' "$user" > "$root/etc/sudoers.d/borzux-ci"
chmod 440 "$root/etc/sudoers.d/borzux-ci"
if ! grep -Eq '^[[:space:]]*(@includedir|#includedir)[[:space:]]+/etc/sudoers.d' "$root/etc/sudoers"; then printf '\n@includedir /etc/sudoers.d\n' >> "$root/etc/sudoers"; fi
guest visudo -c
guest getent hosts borzux
# Validate the actual privileged command lookup without executing shutdown on the builder.
guest su -s /bin/sh "$user" -c 'sudo -n /bin/sh -ec "test \$(command -v poweroff) = /usr/local/sbin/poweroff; test -x /usr/local/sbin/poweroff"'
umount -R "$root"
if grep -Eq '^(kernel-core|kernel-modules|linux-firmware)-' qualified/packages.txt; then echo "Unexpected hardware package"; exit 1; fi
mkfs.erofs -z lz4hc,12 -L kwroot "qualified/$id.erofs" "$root"
fsck.erofs "qualified/$id.erofs"
cp intake/manifest.json qualified/source-manifest.json
sha256sum "qualified/$id.erofs" > qualified/SHA256SUMS
stat -c "%s" "qualified/$id.erofs" | tee qualified/image-bytes.txt
python3 - <<'PY'
import zipfile, pathlib
p=pathlib.Path("qualified/fedora.erofs")
with zipfile.ZipFile("fedora-download.zip","w",compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z: z.write(p,p.name)
print("Download ZIP bytes:",pathlib.Path("fedora-download.zip").stat().st_size)
pathlib.Path("qualified/download-bytes.txt").write_text(str(pathlib.Path("fedora-download.zip").stat().st_size)+"\n")
PY

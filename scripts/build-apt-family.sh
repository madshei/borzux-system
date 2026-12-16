#!/usr/bin/env bash
set -euo pipefail
id=$1
case "$id" in kali|ubuntu) ;; *) exit 2;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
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
rm -f "$root/etc/resolv.conf"
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
mkdir -p "$root/usr/sbin"
printf '#!/bin/sh\nexit 101\n' > "$root/usr/sbin/policy-rc.d"
chmod 755 "$root/usr/sbin/policy-rc.d"
chroot "$root" /bin/sh -ec 'apt-get update; DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends bash sudo passwd util-linux ca-certificates; apt-get clean; rm -rf /var/lib/apt/lists/*; test -z "$(dpkg --audit)"'
rm -f "$root/usr/sbin/policy-rc.d" "$root/etc/resolv.conf"
touch "$root/etc/resolv.conf"
# Reuse licensed PID1 and shutdown adapters from the pinned kernel source.
mkdir -p "$root/usr/local/sbin" "$root/usr/lib" "$root/data" "$root/run" "$root/tmp" "$root/dev" "$root/proc" "$root/sys"
for name in kw-init poweroff reboot halt; do
 install -m 755 "sdk/guest/distro/debian/rootfs/usr/local/sbin/$name" "$root/usr/local/sbin/$name"
done
printf '%s\n' "$id" > "$root/usr/lib/kw-distro"
printf '%s-%s\n' "$id" "$(sha256sum "intake/$id-arm64.tar" | cut -c1-16)" > "$root/usr/lib/kw-image"
printf 'borzux\n' > "$root/etc/hostname"
# Qualification account only; not a production authentication policy.
if ! chroot "$root" getent passwd 1000 >/dev/null; then
 chroot "$root" useradd -m -u 1000 -s /bin/bash borzux
fi
user=$(chroot "$root" getent passwd 1000 | cut -d: -f1)
mkdir -p "$root/etc/sudoers.d"
printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$user" > "$root/etc/sudoers.d/borzux-ci"
chmod 440 "$root/etc/sudoers.d/borzux-ci"
mkfs.erofs -z lz4hc,12 -L kwroot "qualified/$id.erofs" "$root"
fsck.erofs "qualified/$id.erofs"
cp intake/manifest.json qualified/source-manifest.json
sha256sum "qualified/$id.erofs" > qualified/SHA256SUMS

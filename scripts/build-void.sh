#!/usr/bin/env bash
set -euo pipefail
id=$1
test "$id" = void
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
mkdir -p "$root/dev" "$root/proc" "$root/sys" "$root/run"
mount --rbind /dev "$root/dev"
mount --make-rslave "$root/dev"
mount -t proc proc "$root/proc"
mount -t sysfs -o ro,nosuid,nodev,noexec sysfs "$root/sys"
mount -t tmpfs -o mode=755,nosuid,nodev tmpfs "$root/run"
rm -f "$root/etc/resolv.conf"
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
guest /bin/sh -ec 'test -c /dev/null; command -v xbps-install; command -v xbps-query'
# Update XBPS itself before the full rolling-system upgrade. Preserve upstream
# repository configuration, keys and signature verification.
guest /bin/sh -ec '
 xbps-install -Sy xbps
 xbps-install -Suy
 xbps-install -Sy bash sudo shadow util-linux ca-certificates coreutils procps-ng iproute2 iputils curl
 xbps-pkgdb -a
 command -v setsid
 command -v getent
 xbps-query -l
'
guest xbps-query -l > qualified/packages.txt
rm -f "$root"/var/cache/xbps/*.xbps "$root"/var/cache/xbps/*.sig
rm -f "$root/etc/resolv.conf"
touch "$root/etc/resolv.conf"
# Reuse licensed PID1 and shutdown adapters from the pinned kernel source.
mkdir -p "$root/usr/local/sbin" "$root/usr/lib" "$root/data" "$root/run" "$root/tmp" "$root/dev" "$root/proc" "$root/sys"
for name in kw-init poweroff reboot halt; do
 install -m 755 "sdk/guest/distro/debian/rootfs/usr/local/sbin/$name" "$root/usr/local/sbin/$name"
done
# Void's base-files owns /usr/sbin -> /usr/bin. The common kernel layer
# contains a real /usr/sbin directory with kw-overlay, masking that link.
# Restore Void's native layout before starting PID 1; never delete unexpected
# files or weaken XBPS integrity checks. Keep the helper accessible.
mv "$root/usr/local/sbin/kw-init" "$root/usr/local/sbin/kw-init-void-main"
cat > "$root/usr/local/sbin/kw-init" <<'SH'
#!/bin/sh
set -eu
[ "$" = 1 ] || exit 1
if [ ! -L /usr/sbin ]; then
  test -d /usr/sbin
  if [ -f /usr/sbin/kw-overlay ]; then
    test ! -e /usr/bin/kw-overlay
    cp -p /usr/sbin/kw-overlay /usr/bin/kw-overlay
    rm /usr/sbin/kw-overlay
  fi
  rmdir /usr/sbin
  ln -s /usr/bin /usr/sbin
fi
test "$(readlink /usr/sbin)" = /usr/bin
exec /usr/local/sbin/kw-init-void-main
SH
chmod 755 "$root/usr/local/sbin/kw-init"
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
printf 'Defaults secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"\n%s ALL=(ALL) NOPASSWD: ALL\n' "$user" > "$root/etc/sudoers.d/borzux-ci"
chmod 440 "$root/etc/sudoers.d/borzux-ci"
if ! grep -Eq '^[[:space:]]*(@includedir|#includedir)[[:space:]]+/etc/sudoers.d' "$root/etc/sudoers"; then printf '\n@includedir /etc/sudoers.d\n' >> "$root/etc/sudoers"; fi
guest visudo -c
guest getent hosts borzux
# Validate the actual privileged command lookup without executing shutdown on the builder.
guest su -s /bin/sh "$user" -c 'sudo -n /bin/sh -ec "test \$(command -v poweroff) = /usr/local/sbin/poweroff; test -x /usr/local/sbin/poweroff"'
umount -R "$root"
if grep -Eq '^ii (linux[0-9]+\.[0-9]+|linux-firmware[^ ]*)-' qualified/packages.txt; then echo "Unexpected hardware package"; exit 1; fi
mkfs.erofs -z lz4hc,12 -L kwroot "qualified/$id.erofs" "$root"
fsck.erofs "qualified/$id.erofs"
cp intake/manifest.json qualified/source-manifest.json
sha256sum "qualified/$id.erofs" > qualified/SHA256SUMS
stat -c "%s" "qualified/$id.erofs" | tee qualified/image-bytes.txt
python3 - <<'PY'
import zipfile, pathlib
p=pathlib.Path("qualified/void.erofs")
with zipfile.ZipFile("void-download.zip","w",compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z: z.write(p,p.name)
print("Download ZIP bytes:",pathlib.Path("void-download.zip").stat().st_size)
pathlib.Path("qualified/download-bytes.txt").write_text(str(pathlib.Path("void-download.zip").stat().st_size)+"\n")
PY

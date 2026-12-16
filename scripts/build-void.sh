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
# The signed rootfs is only a bootstrap. Install an explicit dependency
# closure into a fresh root using its updated, trusted native XBPS.
du -sbx "$root" | tee qualified/bootstrap-bytes.txt
guest /bin/sh -ec '
 mkdir -p /bx-minimal/etc/xbps.d /bx-minimal/var/db/xbps/keys /bx-minimal/var/cache/xbps /bx-minimal/dev /bx-minimal/proc /bx-minimal/sys
 cp -a /usr/share/xbps.d/. /bx-minimal/etc/xbps.d/
 if [ -d /etc/xbps.d ]; then cp -a /etc/xbps.d/. /bx-minimal/etc/xbps.d/; fi
 cp -a /var/db/xbps/keys/. /bx-minimal/var/db/xbps/keys/
 cp -L /etc/resolv.conf /bx-minimal/etc/resolv.conf
 mount --rbind /dev /bx-minimal/dev
 mount -t proc proc /bx-minimal/proc
 mount -t sysfs -o ro,nosuid,nodev,noexec sysfs /bx-minimal/sys
 XBPS_ARCH=aarch64 xbps-install -r /bx-minimal -Sy base-files glibc bash dash xbps ca-certificates coreutils sudo shadow util-linux procps-ng iproute2 iputils curl dhcpcd grep sed gawk findutils diffutils tar gzip xz less tzdata
 umount -R /bx-minimal/dev
 umount /bx-minimal/proc /bx-minimal/sys
'
umount -R "$root"
mv "$root/bx-minimal" "$work/minimal"
mv "$root" "$work/bootstrap"
mv "$work/minimal" "$root"
mount --bind "$root" "$root"
mount --make-private "$root"
mkdir -p "$root/dev" "$root/proc" "$root/sys" "$root/run"
mount --rbind /dev "$root/dev"
mount --make-rslave "$root/dev"
mount -t proc proc "$root/proc"
mount -t sysfs -o ro,nosuid,nodev,noexec sysfs "$root/sys"
mount -t tmpfs -o mode=755,nosuid,nodev tmpfs "$root/run"
guest /bin/sh -ec 'xbps-pkgdb -a; command -v setsid; command -v getent; command -v bash'
guest xbps-query -l > qualified/packages.txt
du -sb "$root/var/cache/xbps" | tee qualified/cache-before-bytes.txt
# -O retains current-version archives; remove disposable downloads explicitly,
# not the installed database or repository signing keys.
find "$root/var/cache/xbps" -maxdepth 1 -type f -delete
test -z "$(find "$root/var/cache/xbps" -type f -print -quit)"
du -x -B1 -d 2 "$root" | sort -nr | sed -n '1,80p' > qualified/directories.txt
du -sbx "$root" | tee qualified/rootfs-bytes.txt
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
#!/run/kw-lower/bin/busybox sh
# Use the known base tools before starting the distro, not Void's alternatives.
# The shared layer can mask the distro's /usr/sbin symlink. Repair only that
# known conflict in the writable overlay, preserving the original package DB.
export PATH=/run/kw-lower/bin
echo "borzux-void: checking merged /usr layout" >/dev/console
ls -ld /usr/bin /usr/sbin /usr/bin/kw-overlay /usr/sbin/kw-overlay >/dev/console 2>&1 || :
repair() {
  if [ -L /usr/sbin ]; then
    target=$(readlink /usr/sbin) || return 1
    [ "$target" = /usr/bin ] && return 0
    [ "$target" = bin ] || return 1
    rm /usr/sbin || return 1
  else
    [ -d /usr/sbin ] || return 1
    if [ -f /usr/sbin/kw-overlay ]; then
      if [ -e /usr/bin/kw-overlay ]; then
        cmp -s /usr/bin/kw-overlay /usr/sbin/kw-overlay || return 1
      else
        cp -p /usr/sbin/kw-overlay /usr/bin/kw-overlay || return 1
      fi
      rm /usr/sbin/kw-overlay || return 1
    fi
    rmdir /usr/sbin || return 1
  fi
  ln -s /usr/bin /usr/sbin || return 1
  [ "$(readlink /usr/sbin)" = /usr/bin ] || return 1
}
if ! repair >/dev/console 2>&1; then
  echo "borzux-void: layout repair failed; preserving console for diagnosis" >/dev/console
  # Continue to the normal init rather than killing PID1. Qualification
  # explicitly checks the symlink and XBPS, so a failed repair cannot pass.
fi
exec /usr/local/sbin/kw-init-void-main

SH
chmod 755 "$root/usr/local/sbin/kw-init"
printf '%s\n' "$id" > "$root/usr/lib/kw-distro"
printf '%s-minimal-%s\n' "$id" "$(sha256sum qualified/packages.txt | cut -c1-16)" > "$root/usr/lib/kw-image"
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

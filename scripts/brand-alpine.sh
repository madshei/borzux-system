#!/usr/bin/env bash
set -euo pipefail
work=$(mktemp -d)
mnt="$work/mnt"
root="$work/root"
mkdir -p "$mnt" "$root" branded
cleanup(){ if mountpoint -q "$mnt"; then umount "$mnt"; fi; rm -rf "$work"; }
trap cleanup EXIT
mount -t erofs -o loop,ro kernel/alpine.erofs "$mnt"
cp -a "$mnt/." "$root/"
umount "$mnt"
test "$(cat "$root/usr/lib/kw-distro")" = alpine
printf 'borzux\n' > "$root/etc/hostname"
# Preserve existing host aliases and add a local hostname mapping.
if ! grep -Eq '(^|[[:space:]])borzux([[:space:]]|$)' "$root/etc/hosts"; then
 printf '\n127.0.1.1 borzux\n' >> "$root/etc/hosts"
fi
install -m 644 -o 1000 -g 1000 guest/alpine-README.md "$root/home/user/README"
install -D -m 644 guest/ABOUT.md "$root/usr/share/borzux/ABOUT.md"
printf 'Borzux OS — Beyond the Kernel\nAlpine Linux / arm64\n' > "$root/etc/motd"
# Keep existing distro id and file ownership; no overlay deletion.
mkfs.erofs -z lz4hc,12 -L kwroot branded/alpine.erofs "$root"
fsck.erofs branded/alpine.erofs

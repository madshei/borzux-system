#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
[[ $(uname -m) == aarch64 ]] || { echo 'Use a native Linux ARM64 runner'; exit 1; }
[[ $EUID == 0 ]] || { echo 'Run with sudo on a disposable build runner'; exit 1; }
ref=$(cat kernel-ref.txt)
work=$(mktemp -d); root="$work/root"; mnt="$work/mnt"; release="$work/release"
cleanup() { if mountpoint -q "$mnt"; then umount "$mnt"; fi; rm -rf "$work"; }
trap cleanup EXIT
mkdir -p "$root" "$mnt" "$release" "$repo/dist"
python3 scripts/fetch-kernel.py "$ref" "$release"
mount -o loop,ro -t erofs "$release/debian.erofs" "$mnt"
cp -a "$mnt/." "$root/"
umount "$mnt"
# Preserve upstream init, distro identity and data overlay key.
test -f "$root/usr/lib/kw-distro"
[[ $(cat "$root/usr/lib/kw-distro") == debian ]]
if [[ ! -x "$root/usr/local/sbin/kw-init" && ! -x "$root/sbin/init" ]]; then echo 'Missing upstream init'; exit 1; fi
mkdir -p "$root/usr/share/borzux" "$root/opt/borzux/zsh-custom/themes" "$root/etc/apt/sources.list.d" "$root/etc/profile.d" "$root/etc/zsh"
share="$root/usr/share/borzux"
# Record only pristine image README fingerprints, not arbitrary existing user files.
find "$root/root" "$root/home" "$root/etc/skel" -type f \( -name README -o -name README.md -o -name README.txt \) -maxdepth 2 -exec sha256sum {} + 2>/dev/null | cut -d ' ' -f1 | sort -u > "$share/upstream-readme.sha256" || true
install -m 644 guest/README.md "$share/README.md"
install -m 644 guest/ABOUT.md "$share/ABOUT.md"
install -m 644 guest/zshrc "$share/zshrc"
install -D -m 755 guest/borzux-users "$root/usr/local/bin/borzux-users"
install -m 755 guest/session.sh "$share/session.sh"
install -m 755 guest/primary-migrate.sh "$share/primary-migrate.sh"
install -m 755 guest/prepare-account-boot.sh "$share/prepare-account-boot.sh"
install -m 755 guest/login-account.sh "$share/login-account.sh"
install -m 644 guest/borzux.zsh-theme "$root/opt/borzux/zsh-custom/themes/borzux.zsh-theme"
# Only the pristine image is edited; persistent user overlays are untouched.
mkdir -p "$share/original-apt"
for f in "$root/etc/apt/sources.list.d/"*.list "$root/etc/apt/sources.list.d/"*.sources "$root/etc/apt/sources.list"; do
 [[ -e "$f" || -L "$f" ]] || continue
 mv "$f" "$share/original-apt/"
done
install -m 644 config/sources.list "$root/etc/apt/sources.list"
# Temporary build DNS and service suppression (no daemon starts inside chroot).
for f in resolv.conf; do if [[ -e "$root/etc/$f" || -L "$root/etc/$f" ]]; then mv "$root/etc/$f" "$work/$f.original"; fi; done
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
if [[ -e "$root/usr/sbin/policy-rc.d" || -L "$root/usr/sbin/policy-rc.d" ]]; then mv "$root/usr/sbin/policy-rc.d" "$work/policy.original"; fi
printf '#!/bin/sh\nexit 101\n' > "$root/usr/sbin/policy-rc.d"; chmod 755 "$root/usr/sbin/policy-rc.d"
# Use host APT network only in CI. HTTPS requires existing CA certificates.
chroot "$root" /bin/sh -ec 'test -r /usr/share/keyrings/debian-archive-keyring.gpg; test -s /etc/ssl/certs/ca-certificates.crt; apt-get update; DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends zsh git curl ca-certificates adduser passwd util-linux alsa-utils; apt-get clean; rm -rf /var/lib/apt/lists/*'
rm -f "$root/usr/sbin/policy-rc.d" "$root/etc/resolv.conf"
if [[ -e "$work/policy.original" || -L "$work/policy.original" ]]; then mv "$work/policy.original" "$root/usr/sbin/policy-rc.d"; fi
if [[ -e "$work/resolv.conf.original" || -L "$work/resolv.conf.original" ]]; then mv "$work/resolv.conf.original" "$root/etc/resolv.conf"; fi
# Bundle Oh My Zsh without running a remote installer as root; record resolved revision.
git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$work/omz"
if [[ -n ${OMZ_REF:-} ]]; then git -C "$work/omz" fetch --depth 1 origin "$OMZ_REF"; git -C "$work/omz" checkout --detach FETCH_HEAD; fi
git -C "$work/omz" rev-parse HEAD > "$share/oh-my-zsh.commit"
rm -rf "$work/omz/.git"; cp -a "$work/omz" "$root/opt/borzux/oh-my-zsh"
# Standard passwd shell; upstream launcher may explicitly select a shell (device test required).
python3 - "$root" <<'PY'
import pathlib,sys
r=pathlib.Path(sys.argv[1]); p=r/'etc/passwd'; rows=[]
for line in p.read_text().splitlines():
 fields=line.split(':')
 if len(fields)==7 and fields[0] in ('root','user') and fields[6] not in ('/bin/false','/usr/sbin/nologin'): fields[6]='/usr/bin/zsh'
 rows.append(':'.join(fields))
p.write_text('\n'.join(rows)+'\n')
PY
printf 'borzux\n' > "$root/etc/hostname"
printf 'Borzux OS — Beyond the Kernel\nDebian 13 · Borzux HyperEngine\n' > "$root/etc/motd"
printf '%s\n' '[ ! -r /usr/share/borzux/session.sh ] || sh /usr/share/borzux/session.sh' > "$root/etc/profile.d/borzux.sh"
printf '\n%s\n' '[[ ! -r /usr/share/borzux/session.sh ]] || sh /usr/share/borzux/session.sh' >> "$root/etc/zsh/zshrc"
# login(1) may rebuild the environment; PAM and Zsh both receive a UTF-8 default.
install -d "$root/etc/default" "$root/etc/zsh"
python3 scripts/configure-locale.py "$root"
install -m 644 guest/utf8.zsh "$share/utf8.zsh"
printf '\n%s\n' '[ ! -r /usr/share/borzux/utf8.zsh ] || . /usr/share/borzux/utf8.zsh' >> "$root/etc/zsh/zshenv"
# C.UTF-8 is supplied by glibc on Debian; fail CI rather than ship a broken locale.
[[ $(chroot "$root" /usr/bin/env LC_ALL=C.UTF-8 /usr/bin/locale charmap) == UTF-8 ]]
[[ $(chroot "$root" /usr/bin/env LC_ALL=C /usr/bin/zsh -c 'locale charmap') == UTF-8 ]]
python3 scripts/patch-init.py "$root"
bash -n "$root/usr/local/sbin/kw-init"
test -x "$root/bin/login" || test -x "$root/usr/bin/login"
# Exercise account migration on a disposable copy of the actual ARM64 image.
bash tests/test-image-account.sh "$root"
# Assert the real binaries exist and start under ARM64 before packing.
chroot "$root" /usr/bin/zsh -f -c 'print -r -- "Zsh OK: $ZSH_VERSION"'
chroot "$root" /usr/bin/git --version
chroot "$root" /usr/bin/curl --version | head -n 1
# Kernel has EROFS ZIP support; LZ4HC retains upstream-compatible fast decoding.
mkfs.erofs -z lz4hc,12 -L kwroot "$work/debian.erofs" "$root"
size=$(stat -c %s "$work/debian.erofs")
echo "Compressed Debian EROFS: $size bytes (RC1: 267280384)"
[[ $size -lt 267280384 ]] || { echo 'Compressed image is not smaller than RC1'; exit 1; }
fsck.erofs "$work/debian.erofs"
mount -o loop,ro -t erofs "$work/debian.erofs" "$mnt"
cmp config/sources.list "$mnt/etc/apt/sources.list"
python3 scripts/verify-image-tree.py "$root" "$mnt"
test -x "$mnt/usr/bin/zsh"; test -f "$mnt/opt/borzux/oh-my-zsh/oh-my-zsh.sh"; test "$(cat "$mnt/usr/lib/kw-distro")" = debian
umount "$mnt"
# System artifact intentionally separate from web runtime metadata: the consumer must rebuild it.
cp "$work/debian.erofs" dist/debian.erofs
cp "$release/"unkernel*.wasm* "$release/alpine.erofs" dist/
for n in virgl.mjs virgl.wasm kwvk-naga.wasm; do [[ ! -f "$release/$n" ]] || cp "$release/$n" dist/; done
cp "$release/distros.json" dist/upstream-distros.json
cp "$share/oh-my-zsh.commit" dist/
chroot "$root" dpkg-query -W > dist/debian-packages.txt
printf "%s\n" "https://github.com/madshei/borzux-kernel/commit/$ref" > dist/upstream-source.txt
for n in LICENSE.txt LICENSE; do if [[ -f "$root/opt/borzux/oh-my-zsh/$n" ]]; then cp "$root/opt/borzux/oh-my-zsh/$n" dist/oh-my-zsh-LICENSE.txt; break; fi; done
python3 scripts/manifest.py dist "$ref"

#!/bin/bash
# The initramfs has already mounted the persistent root and /proc. This must
# run before kw/rc: rc starts the Wayland relay as the primary user.
set -euo pipefail
primary=$(getent passwd 1000 | cut -d: -f1)
[[ -n $primary && $primary != root ]] || { echo 'Borzux: missing UID 1000' >&2; exit 1; }
read -r cmdline < /proc/cmdline
[[ " $cmdline " == *' kw.user=1000 '* ]] || { echo 'Borzux: expected kw.user=1000; account migration disabled' >&2; exit 1; }
# kwtty accepts a numeric UID. The Wayland launcher passes a NAME to su,
# so resolve the UID before its upstream id/su path. The base layer wins
# over the distro image; patch a copy in the writable overlay, not the kernel.
p=/usr/lib/kw/bin/wland
anchor='for w in $c; do case $w in kw.user=*) user=${w#kw.user=} ;; esac; done'
marker='# BORZUX_UID1000_WLAND'
if ! grep -Fxq "$marker" "$p"; then
 [[ -f $p && ! -L $p && $(grep -Fc "$anchor" "$p") == 1 ]] || { echo 'Borzux: unexpected Wayland launcher; account migration disabled' >&2; exit 1; }
 t=$(mktemp /usr/lib/kw/bin/.wland-borzux.XXXXXX)
 trap 'rm -f -- "$t"' EXIT
 # Use a literal insertion so neither the build shell nor awk expands $bb.
 awk -v anchor="$anchor" '{print; if (index($0,anchor) && $0 ~ /^[[:space:]]*for w in /) {print "# BORZUX_UID1000_WLAND"; print "\tif [ \"$user\" = 1000 ]; then user=$($bb awk -F: '\''$3 == 1000 { print $1; exit }'\'' /etc/passwd); [ -n \"$user\" ] || exit 1; fi"}}' "$p" > "$t"
 # The upstream line has indentation, so verify the insertion explicitly.
 grep -Fxq "$marker" "$t"
 /bin/sh -n "$t"
 chmod --reference="$p" "$t"; chown --reference="$p" "$t"
 mv -f -- "$t" "$p"
 trap - EXIT
fi

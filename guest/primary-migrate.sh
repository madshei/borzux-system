#!/bin/bash
# Invoked by Debian init before console and kwtty start. Never log passwords.
set -Eeuo pipefail
state=/var/lib/borzux-account
valid_name() { [[ $1 =~ ^[a-z][a-z0-9_-]{0,31}$ && $1 != root && $1 != user ]]; }
rollback() {
 trap - ERR
 echo 'Borzux account migration interrupted or failed; restoring account database.' >&2
 [[ -f "$state/recovery/ready" ]] || { echo 'Recovery incomplete; manual recovery required.' >&2; return 1; }
 if [ -d /home/"$name" ] && [ ! -e /home/user ]; then mv -- /home/"$name" /home/user || return 1; fi
 for f in passwd shadow group gshadow; do cp -a "$state/recovery/$f" /etc/"$f" || return 1; done
 if [ -f "$state/recovery/kw-user" ]; then cp -a "$state/recovery/kw-user" /etc/sudoers.d/kw-user || return 1; fi
 mv "$state/in-progress" "$state/failed" || return 1
 sync
}
if [ -f "$state/in-progress" ]; then
 read -r name < "$state/in-progress"
 valid_name "$name" || exit 1
 rollback
 exit 1
fi
[ -f "$state/pending" ] || exit 0
read -r name < "$state/pending"
valid_name "$name" || exit 1
[[ $(id -u user) == 1000 && $(id -g user) == 1000 ]] || exit 1
[[ $(getent group 1000 | cut -d: -f1) == user ]] || exit 1
! getent passwd "$name" >/dev/null && ! getent group "$name" >/dev/null && [[ ! -e /home/$name && ! -L /home/$name ]] || exit 1
[[ -d /home/user && ! -L /home/user ]] || exit 1
getent group sudo >/dev/null
# A password must exist before removing the old passwordless sudo rule.
shadow=$(getent shadow user | cut -d: -f2)
[[ -n $shadow && $shadow != '!'* && $shadow != '*'* ]] || exit 1
unset shadow
# Keep a root-only recovery copy before any account mutation.
install -d -m 0700 "$state/recovery"
rm -f "$state/recovery/ready" "$state/recovery/kw-user"
cp -a /etc/passwd /etc/shadow /etc/group /etc/gshadow "$state/recovery/"
if [ -f /etc/sudoers.d/kw-user ]; then cp -a /etc/sudoers.d/kw-user "$state/recovery/"; fi
: > "$state/recovery/ready"
sync
mv "$state/pending" "$state/in-progress"
sync
trap 'rollback; exit 1' ERR
usermod -l "$name" -d "/home/$name" -m -s /usr/bin/zsh user
groupmod -n "$name" user
usermod -aG sudo "$name"
# Only remove upstream's known dedicated rule, not arbitrary local policies.
if [ -f /etc/sudoers.d/kw-user ]; then rm -- /etc/sudoers.d/kw-user; fi
visudo -c >/dev/null
sudo -l -U "$name" >/dev/null
[[ $(id -u "$name") == 1000 && $(id -g "$name") == 1000 ]]
sync
mv "$state/in-progress" "$state/completed"
trap - ERR
sync
printf 'Borzux primary account configured: %s\n' "$name"

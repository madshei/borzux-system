#!/bin/bash
# Invoked by Debian init before console and kwtty start. Never log passwords.
set -Eeuo pipefail
state=/var/lib/borzux-account
[[ -f "$state/pending" || -f "$state/in-progress" ]] || exit 0
umask 077
log="$state/migration.log"
exec 3>&2
exec >>"$log" 2>&1
step=preflight
note() { printf '%s: %s\n' "$(date -u +%FT%TZ)" "$*"; }
fail() { note "FAILED at $step: $*"; printf 'Borzux account migration failed at %s; see migration.log\n' "$step" >&3; exit 1; }
trap 'fail "exit $? at line $LINENO"' ERR
note 'Starting primary account migration'
valid_name() { [[ $1 =~ ^[a-z][a-z0-9_-]{0,31}$ && $1 != root && $1 != user ]]; }
rollback() {
 trap - ERR
 note "Rollback after $step"
 printf 'Borzux account migration failed at %s; restoring account database.\n' "$step" >&3
 [[ -f "$state/recovery/ready" ]] || { note "Recovery incomplete; manual recovery required"; return 1; }
 if [ -d /home/"$name" ] && [ ! -e /home/user ]; then mv -- /home/"$name" /home/user || return 1; fi
 for f in passwd shadow group gshadow; do cp -a "$state/recovery/$f" /etc/"$f" || return 1; done
 for f in subuid subgid; do
  if [ -f "$state/recovery/$f" ]; then cp -a "$state/recovery/$f" /etc/"$f" || return 1; fi
 done
 if [ -f "$state/recovery/kw-user" ]; then cp -a "$state/recovery/kw-user" /etc/sudoers.d/kw-user || return 1; fi
 mv "$state/in-progress" "$state/failed" || return 1
 sync
}
if [ -f "$state/in-progress" ]; then
 read -r name < "$state/in-progress"
 valid_name "$name" || fail "Invalid account name"
 rollback
 exit 1
fi
[ -f "$state/pending" ] || exit 0
read -r name < "$state/pending"
valid_name "$name" || fail "Invalid account name"
[[ $(id -u user) == 1000 && $(id -g user) == 1000 ]] || fail "Unexpected primary UID/GID"
[[ $(getent group 1000 | cut -d: -f1) == user ]] || fail "Unexpected primary group"
! getent passwd "$name" >/dev/null && ! getent group "$name" >/dev/null && [[ ! -e /home/$name && ! -L /home/$name ]] || fail "Name/group/home already exists"
[[ -d /home/user && ! -L /home/user ]] || fail "Invalid source home"
getent group sudo >/dev/null || fail "Missing sudo group"
# Refuse to alter a live account, rather than killing an unrelated process.
for status in /proc/[0-9]*/status; do
 [[ -r "$status" ]] || continue
 if awk '$1=="Uid:" && ($2==1000 || $3==1000 || $4==1000 || $5==1000){found=1} END{exit !found}' "$status" 2>/dev/null; then
  fail "UID 1000 already active: ${status%/status}"
 fi
done
# A password must exist before removing the old passwordless sudo rule.
shadow=$(getent shadow user | cut -d: -f2)
[[ -n $shadow && $shadow != '!'* && $shadow != '*'* ]] || fail "Set a password first"
unset shadow
# Keep a root-only recovery copy before any account mutation.
step=backup
install -d -m 0700 "$state/recovery"
rm -f "$state/recovery/ready" "$state/recovery/kw-user" "$state/recovery/subuid" "$state/recovery/subgid"
cp -a /etc/passwd /etc/shadow /etc/group /etc/gshadow "$state/recovery/"
for f in subuid subgid; do if [ -f /etc/"$f" ]; then cp -a /etc/"$f" "$state/recovery/"; fi; done
if [ -f /etc/sudoers.d/kw-user ]; then cp -a /etc/sudoers.d/kw-user "$state/recovery/"; fi
: > "$state/recovery/ready"
sync
mv "$state/pending" "$state/in-progress"
sync
trap 'rc=$?; note "ERROR $rc at $step, line $LINENO"; rollback; exit 1' ERR
step=rename-user
usermod -l "$name" -d "/home/$name" -m -s /usr/bin/zsh user
step=rename-group
groupmod -n "$name" user
step=enable-sudo
usermod -aG sudo "$name"
# Only remove upstream's known dedicated rule, not arbitrary local policies.
if [ -f /etc/sudoers.d/kw-user ]; then rm -- /etc/sudoers.d/kw-user; fi
step=validate-sudo
visudo -c >/dev/null
sudo -l -U "$name" >/dev/null
[[ $(id -u "$name") == 1000 && $(id -g "$name") == 1000 ]]
step=commit
sync
mv "$state/in-progress" "$state/completed"
trap - ERR
sync
note "Completed account migration: $name"
printf 'Borzux primary account configured: %s\n' "$name" >&3

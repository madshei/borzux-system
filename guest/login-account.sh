#!/bin/sh
# PAM login hook. No password is passed to this script. Only the real
# primary account can log in at hvc0. Session authorization is root-owned.
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin; export PATH
[ "${PAM_SERVICE:-}" = login ] || exit 1
[ "$(id -u)" = 0 ] || exit 1
name=$(getent passwd 1000 | cut -d: -f1)
[ -n "$name" ] && [ "$name" != root ] && [ "${PAM_USER:-}" = "$name" ] || exit 1
case ${PAM_TYPE:-} in
 auth) exit 0 ;;
 open_session)
   umask 077
   install -d -m 0700 /run/borzux-auth
   : > /run/borzux-auth/ready
   # Not a credential: a readiness notification to the console host.
   [ ! -c /dev/hvc0 ] || printf '\nBORZUX_SESSION_READY\n' > /dev/hvc0
   ;;
 *) exit 1 ;;
esac

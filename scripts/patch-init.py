#!/usr/bin/env python3
"""Install the exact boot ordering and PAM gate in the pinned Debian image."""
from pathlib import Path
import sys
root=Path(sys.argv[1]); p=root/'usr/local/sbin/kw-init'; s=p.read_text()
def replace(old,new):
 global s
 assert s.count(old)==1, f'Unexpected init anchor: {old}'
 s=s.replace(old,new)
replace('\n/usr/lib/kw/rc\n','''
# Borzux: the persistent overlay is mounted by /init; no UID 1000
# services may run yet. kw/rc starts the Wayland relay.
borzux_prepared=0
if /bin/bash /usr/share/borzux/prepare-account-boot.sh; then
    borzux_prepared=1
    /bin/bash /usr/share/borzux/primary-migrate.sh || echo Borzux-account-migration-failed >&2
else
    echo 'Borzux: account migration skipped (runtime preflight failed)' >&2
fi
# Never let a renamed primary account fall back to a root console.
borzux_primary=$(getent passwd 1000 | cut -d: -f1)
if [ -z "$borzux_primary" ] || [ "$borzux_primary" = root ] || { [ "$borzux_primary" != user ] && [ "$borzux_prepared" = 0 ]; }; then
    echo 'Borzux: missing primary account; refusing interactive boot' >&2
    while :; do sleep 60; done
fi
/usr/lib/kw/rc
# A passwordless first-run bootstrap is allowed only for the original user
# with no usable password. Once a password exists, use real PAM login.
borzux_password=$(getent shadow "$borzux_primary" | cut -d: -f2)
borzux_login=1
if [ "$borzux_primary" = user ]; then
    case "$borzux_password" in ''|'!'*|'*'*) borzux_login=0 ;; esac
fi
unset borzux_password
install -d -m 0700 /run/borzux-auth
if [ "$borzux_login" = 0 ]; then
    : > /run/borzux-auth/ready
    printf '\\nBORZUX_SESSION_READY\\n'
else
    printf '\\nBorzux OS — enter your Linux password in the console to unlock the desktop.\\n'
fi
''')
replace('console() { setsid -c /usr/bin/kwbox tty login <>/dev/hvc0 >&0 2>&0 & role[$!]=console; started[$!]=$SECONDS; }','''console() {
    if [ "$borzux_login" = 1 ]; then
        # Machine-readable account identity, emitted by PID 1 on every
        # retry cycle. No password or hash is included.
        printf '\\nBORZUX_LOGIN_REQUIRED %s\\n' "$borzux_primary"
        TERM=xterm-256color LC_ALL=C.UTF-8 setsid -c /bin/login "$borzux_primary" <>/dev/hvc0 >&0 2>&0 &
    else
        setsid -c /usr/bin/kwbox tty login <>/dev/hvc0 >&0 2>&0 &
    fi
    role[$!]=console; started[$!]=$SECONDS
}''')
replace('kwtty() { { /usr/lib/kw/net wait 2>/dev/null; exec /usr/bin/kwbox tty serve; } </dev/null & role[$!]=kwtty; started[$!]=$SECONDS; }','''kwtty() {
    # No host-created shell, app or explicit root session until PAM opens a
    # real console session. Auth state is in tmpfs and resets on cold boot.
    { while [ ! -f /run/borzux-auth/ready ]; do sleep 0.2; done; /usr/lib/kw/net wait 2>/dev/null; exec /usr/bin/kwbox tty serve; } </dev/null &
    role[$!]=kwtty; started[$!]=$SECONDS
}''')
p.write_text(s)
p=root/'etc/pam.d/login'; s=p.read_text(); assert 'borzux/login-account.sh' not in s
# Place the account restriction before any sufficient auth rule. The session
# hook runs only when login opens a session after PAM authentication.
s='auth requisite pam_exec.so quiet seteuid /usr/share/borzux/login-account.sh\n'+s+'\nsession required pam_exec.so quiet seteuid type=open_session /usr/share/borzux/login-account.sh\n'
p.write_text(s)

# util-linux login retains the supplied account on retry. PID1 respawns
# login with the primary account after the attempt limit.
p=root/'etc/login.defs'
settings={'LOGIN_KEEP_USERNAME':'yes','LOGIN_RETRIES':'3','FAIL_DELAY':'3','LOGIN_TIMEOUT':'90'}
rows=[line for line in p.read_text().splitlines() if not (line.split() and line.split()[0] in settings)]
p.write_text('\n'.join(rows+[f'{key} {value}' for key,value in settings.items()])+'\n')

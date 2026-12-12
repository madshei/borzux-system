from pathlib import Path
import os, subprocess, tempfile
root=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as d:
 r=Path(d); init=r/'usr/local/sbin/kw-init'; init.parent.mkdir(parents=True)
 init.write_text('''#!/bin/bash
/usr/lib/kw/rc
console() { setsid -c /usr/bin/kwbox tty login <>/dev/hvc0 >&0 2>&0 & role[$!]=console; started[$!]=$SECONDS; }
kwtty() { { /usr/lib/kw/net wait 2>/dev/null; exec /usr/bin/kwbox tty serve; } </dev/null & role[$!]=kwtty; started[$!]=$SECONDS; }
console
kwtty
''')
 pam=r/'etc/pam.d/login';pam.parent.mkdir(parents=True);pam.write_text('auth required pam_unix.so\n'); (r/'etc/login.defs').write_text('LOGIN_RETRIES 5\nLOGIN_KEEP_USERNAME no\nFAIL_DELAY 1\n')
 subprocess.run(['python3',str(root/'scripts/patch-init.py'),str(r)],check=True)
 assert (r/'etc/login.defs').read_text() == 'LOGIN_KEEP_USERNAME yes\nLOGIN_RETRIES 3\nFAIL_DELAY 3\nLOGIN_TIMEOUT 90\n'
 t=init.read_text();subprocess.run(['bash','-n',str(init)],check=True)
 assert t.index('/usr/share/borzux/primary-migrate.sh') < t.index('\n/usr/lib/kw/rc\n')
 assert '/bin/login "$borzux_primary"' in t and 'login -f' not in t
 assert t.index('BORZUX_LOGIN_REQUIRED %s') < t.index('/bin/login "$borzux_primary"')
 assert t.index('while [ ! -f /run/borzux-auth/ready ]') < t.index('exec /usr/bin/kwbox tty serve')
 assert pam.read_text().startswith('auth requisite pam_exec.so') and 'type=open_session' in pam.read_text()
 # Exercise exact Wayland patch with the upstream line (including indentation).
 wland=r/'usr/lib/kw/bin/wland';wland.parent.mkdir(parents=True)
 wland.write_text('''#!/bin/sh
bb=/usr/bin/env
user=
read -r c < /proc/cmdline
\tfor w in $c; do case $w in kw.user=*) user=${w#kw.user=} ;; esac; done
printf '%s\\n' "$user"
''');wland.chmod(0o755)
 (r/'proc').mkdir();(r/'proc/cmdline').write_text('console=hvc0 kw.user=1000 kw.wayland=1\n');(r/'etc/passwd').write_text('personal:x:1000:1000::/home/personal:/bin/sh\n')
 b=r/'bin';b.mkdir();p=b/'getent';p.write_text('#!/bin/sh\necho personal:x:1000:1000::/home/personal:/bin/sh\n');p.chmod(0o755)
 p=b/'id';p.write_text('#!/bin/sh\necho 0\n');p.chmod(0o755)
 env={**os.environ,'PATH':str(b)+':'+os.environ['PATH']}
 prep=r/'prepare.sh';prep.write_text((root/'guest/prepare-account-boot.sh').read_text().replace('/proc/cmdline',str(r/'proc/cmdline')).replace('/usr/lib/kw/bin',str(wland.parent)).replace('/etc/passwd',str(r/'etc/passwd')))
 subprocess.run(['bash',str(prep)],env=env,check=True)
 text=wland.read_text();assert text.count('# BORZUX_UID1000_WLAND')==1
 subprocess.run(['bash',str(prep)],env=env,check=True);assert wland.read_text()==text
 wland.write_text(text.replace('/proc/cmdline',str(r/'proc/cmdline')))
 assert subprocess.check_output(['sh',str(wland)],text=True).strip()=='personal'
 (r/'proc/cmdline').write_text('console=hvc0 kw.wayland=1\n')
 assert subprocess.run(['bash',str(prep)],env=env,capture_output=True).returncode!=0
 # Verify hook authorizes only the primary account, never root or a different service.
 auth=r/'auth.sh';auth.write_text((root/'guest/login-account.sh').read_text().replace('PATH=/usr/sbin:/usr/bin:/sbin:/bin; export PATH','').replace('/run/borzux-auth',str(r/'auth')).replace('/dev/hvc0',str(r/'fake-hvc0')))
 for service,user,kind,ok in [('login','root','auth',False),('su','personal','auth',False),('login','personal','auth',True),('login','personal','open_session',True)]:
  proc=subprocess.run(['sh',str(auth)],env={**env,'PAM_SERVICE':service,'PAM_USER':user,'PAM_TYPE':kind}); assert (proc.returncode==0)==ok
  if kind=='auth':assert not (r/'auth/ready').exists()
 assert (r/'auth/ready').is_file()
print('Boot order, numeric Wayland routing, PAM hook and readiness gate fixtures passed.')

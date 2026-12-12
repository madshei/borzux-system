#!/usr/bin/env python3
"""Exercise the boot-time migration script against a disposable simulated guest.
No host account files, password commands, or sudo configuration are touched.
"""
from pathlib import Path
import os, subprocess, tempfile
ROOT=Path(__file__).resolve().parents[1]
source=(ROOT/'guest/primary-migrate.sh').read_text()
MOCK=r'''#!/usr/bin/env python3
import os, sys
from pathlib import Path
r=Path(os.environ['FAKE_GUEST']); cmd=Path(sys.argv[0]).name; a=sys.argv[1:]
def rows(f): return [x.split(':') for x in (r/'etc'/f).read_text().splitlines()]
def put(f, rr): (r/'etc'/f).write_text(''.join(':'.join(x)+'\n' for x in rr))
def lookup(f,key):
 return next((x for x in rows(f) if x[0]==key or (f in ('passwd','group') and x[2]==key)),None)
if cmd=='id':
 x=lookup('passwd',a[1]);
 if not x: sys.exit(1)
 print(x[2 if a[0]=='-u' else 3]); sys.exit(0)
if cmd=='getent':
 x=lookup(a[0],a[1]);
 if not x: sys.exit(2)
 print(':'.join(x));sys.exit(0)
if cmd=='usermod' and a[0]=='-l':
 new=a[1];old=a[-1]; rr=rows('passwd');x=next(x for x in rr if x[0]==old);x[0]=new;x[5]='/home/'+new;put('passwd',rr)
 rr=rows('shadow');next(x for x in rr if x[0]==old)[0]=new;put('shadow',rr)
 (r/'home'/old).rename(r/'home'/new);sys.exit(0)
if cmd=='groupmod':
 if os.environ.get('FAIL_GROUPMOD')=='1':sys.exit(1)
 for f in ('group','gshadow'):
  rr=rows(f);next(x for x in rr if x[0]==a[-1])[0]=a[1];put(f,rr)
 sys.exit(0)
if cmd=='usermod' and a[0]=='-aG':
 rr=rows('group');x=next(x for x in rr if x[0]=='sudo');x[3]=a[-1];put('group',rr);sys.exit(0)
if cmd=='sudo':sys.exit(0 if lookup('group','sudo')[3]==a[-1] else 1)
if cmd in ('visudo','sync'):sys.exit(0)
sys.exit(99)
'''
def trial(fail=False, conflict=False):
 with tempfile.TemporaryDirectory(prefix='borzux-migration-') as td:
  r=Path(td); etc=r/'etc'; etc.mkdir(); (etc/'sudoers.d').mkdir(); (r/'home/user').mkdir(parents=True); (r/'bin').mkdir(); (r/'proc').mkdir(); state=r/'var/lib/borzux-account';state.mkdir(parents=True)
  originals={'passwd':'root:x:0:0:root:/root:/bin/sh\nuser:x:1000:1000::/home/user:/usr/bin/zsh\n','shadow':'root:!:0:0:99999:7:::\nuser:fixture-hash:0:0:99999:7:::\n','group':'root:x:0:\nuser:x:1000:\nsudo:x:27:\n','gshadow':'root:!::\nuser:!::\nsudo:!::\n'}
  if conflict: originals['passwd']+='personal:x:1001:1001::/home/personal:/usr/bin/zsh\n'
  for f,s in originals.items():(etc/f).write_text(s)
  (etc/'sudoers.d/kw-user').write_text('user ALL=(ALL:ALL) NOPASSWD: ALL\n'); (r/'home/user/marker').write_text('preserve me'); (state/'pending').write_text('personal\n')
  for cmd in ('id','getent','usermod','groupmod','sudo','visudo','sync'):
   p=r/'bin'/cmd;p.write_text(MOCK);p.chmod(0o755)
  script=source.replace('/var/lib/borzux-account',str(state)).replace('/home/',str(r/'home')+'/').replace('/etc/',str(etc)+'/').replace('/proc/',str(r/'proc')+'/')
  p=r/'migration.sh';p.write_text(script)
  env={**os.environ,'PATH':str(r/'bin')+':'+os.environ['PATH'],'FAKE_GUEST':str(r),'FAIL_GROUPMOD':'1' if fail else '0'}
  ret=subprocess.run(['bash',str(p)],env=env,capture_output=True,text=True)
  if fail or conflict:
   assert ret.returncode!=0,ret.stdout
   assert (r/'home/user/marker').read_text()=='preserve me'
   assert not (r/'home/personal').exists()
   assert all((etc/f).read_text()==s for f,s in originals.items()),ret.stderr
   assert (etc/'sudoers.d/kw-user').exists()
   assert (state/('failed' if fail else 'pending')).exists(),ret.stderr
  else:
   assert ret.returncode==0,(ret.stdout,ret.stderr)
   assert (r/'home/personal/marker').read_text()=='preserve me'
   assert not (r/'home/user').exists()
   assert 'personal:x:1000:1000:' in (etc/'passwd').read_text()
   assert 'sudo:x:27:personal' in (etc/'group').read_text()
   assert not (etc/'sudoers.d/kw-user').exists()
   assert (state/'completed').exists()
trial();trial(fail=True);trial(conflict=True)
print('Primary account migration fixture: rename, sudo, marker preservation, rollback and conflict rejection passed.')

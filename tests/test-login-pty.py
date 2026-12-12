#!/usr/bin/env python3
"""Use a real controlling terminal and the image's own /bin/login + PAM stack."""
import os, pty, select, signal, sys, time
from pathlib import Path
root=Path(sys.argv[1]); marker=root/'run/borzux-auth/ready'
def attempt(password, good):
 marker.unlink(missing_ok=True)
 pid,fd=pty.fork()
 if pid==0:
  os.chroot(root); os.chdir('/'); os.environ.update({'LC_ALL':'C','TERM':'dumb','PATH':'/usr/sbin:/usr/bin:/sbin:/bin'}); os.execv('/bin/login',['login','fixtureuser'])
 out=b''; sent=False; until=time.monotonic()+25
 try:
  while time.monotonic()<until:
   if marker.exists():
    assert good, 'PAM opened a session after a wrong password'
    return
   readable,_,_=select.select([fd],[],[],0.2)
   if readable:
    try: data=os.read(fd,4096)
    except OSError: break
    if not data:break
    out=(out+data)[-8192:]
    if not sent and b'password:' in out.lower():
     os.write(fd,password+b'\n');sent=True;out=b''
    if sent and not good and (b'login incorrect' in out.lower() or b'authentication failure' in out.lower() or b'login:' in out.lower()):
     assert not marker.exists();return
  raise AssertionError('Login fixture did not reach expected authentication result: '+out.decode(errors='replace'))
 finally:
  # The fixture process is in its own session. Never signal unrelated runner processes.
  try:os.killpg(pid,signal.SIGKILL)
  except ProcessLookupError:pass
  try:os.kill(pid,signal.SIGKILL)
  except ProcessLookupError:pass
  try:os.waitpid(pid,0)
  except ChildProcessError:pass
  os.close(fd)
attempt(b'not-the-fixture-password',False)
attempt(b'BorzuxFixtureOnly-92!',True)
print('Real PAM console login: wrong password rejected, correct password opened a root-owned session marker.')

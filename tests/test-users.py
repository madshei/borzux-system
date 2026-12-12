"""Run the actual menu with fake account data and command recorders."""
from pathlib import Path
import tempfile, subprocess
source = Path(__file__).resolve().parents[1] / 'guest/borzux-users'
with tempfile.TemporaryDirectory() as work:
    d = Path(work)
    (d/'accounts').write_text('root:x:0:0::/root:/bin/bash\nowner:x:1000:1000::/home/owner:/bin/bash\nsecond:x:1001:1001::/home/second:/bin/sh\nservice:x:1002:1002::/:/usr/sbin/nologin\n')
    (d/'getent').write_text('#!/bin/sh\ngrep -F "$2:" '+str(d/'accounts')+' || exit 2\n')
    for tool in ['sudo','passwd','su']:
        (d/tool).write_text('#!/bin/sh\necho '+tool+' "$@" > '+str(d/'called')+'\n')
    for tool in ['getent','sudo','passwd','su']: (d/tool).chmod(0o755)
    script = source.read_text().replace('PATH=/usr',f'PATH={d}:/usr').replace('/etc/passwd',str(d/'accounts')).replace('$EUID','1000')
    for action,name,expected in [(1,'newuser','sudo /usr/sbin/adduser newuser'),(1,'owner',None),(2,'second','sudo /usr/bin/passwd second'),(2,'owner',None),(3,'second','su - second'),(4,'','passwd'),(3,'service',None),(3,'missing',None),(1,'root',None),(2,'root',None),(1,'-x',None),(1,'a;id',None)]:
        log=d/'called'
        log.unlink(missing_ok=True)
        p=subprocess.run(['bash','-c',script],input=f'{action}\n{name}\n',text=True,capture_output=True)
        assert 'second' in p.stdout and 'service' not in p.stdout
        assert (p.returncode==0)==bool(expected), (action,name,p.stderr)
        assert (log.read_text().strip() if log.exists() else None)==expected
print('12 account menu fixtures passed')

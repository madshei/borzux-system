#!/usr/bin/env python3
from pathlib import Path
import tempfile, subprocess, os
root=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as d:
 r=Path(d); (r/'etc/default').mkdir(parents=True)
 (r/'etc/environment').write_text('LANG=C\nLC_ALL=C\nOTHER=keep\n')
 for _ in range(2): subprocess.run(['python3',str(root/'scripts/configure-locale.py'),str(r)],check=True)
 assert (r/'etc/environment').read_text()=='OTHER=keep\nLANG=C.UTF-8\n'
 assert (r/'etc/default/locale').read_text()=='LANG=C.UTF-8\n'
 helper=root/'guest/utf8.zsh'
 for values, expected in [({'LANG':'C','LC_ALL':'C'},'C.UTF-8'),({'LANG':'POSIX'},'C.UTF-8'),({'LANG':'en_US.UTF-8'},'en_US.UTF-8'),({},'C.UTF-8')]:
  env={k:v for k,v in os.environ.items() if not (k.startswith('LC_') or k=='LANG')};env.update(values)
  got=subprocess.check_output(['sh','-c','. "$1"; printf "%s" "$LANG"','sh',str(helper)],env=env,text=True)
  assert got==expected,(got,expected)
print('UTF-8 config and shell-default fixtures passed; real Zsh/ARM64 check runs in image build.')

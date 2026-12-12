#!/usr/bin/env python3
"""Set default UTF-8 in the shipped image, not the runner or user overlay."""
from pathlib import Path
import sys
root=Path(sys.argv[1])
for name in ('etc/default/locale','etc/environment'):
 p=root/name
 if p.is_symlink(): raise SystemExit(f"Unexpected locale config symlink: {p}")
 rows=p.read_text().splitlines() if p.exists() else []
 rows=[line for line in rows if not line.lstrip().startswith(('LANG=', 'LC_ALL=', 'LC_CTYPE='))]
 p.write_text('\n'.join(rows+['LANG=C.UTF-8'])+'\n')

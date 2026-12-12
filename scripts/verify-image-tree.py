#!/usr/bin/env python3
"""Read back every regular file in the mounted compressed image, preserving identity and permissions."""
import hashlib, os, stat, sys
from pathlib import Path
source, image=map(Path,sys.argv[1:3])
def inventory(root):
 return {p.relative_to(root) for p in root.rglob('*')}
left,right=inventory(source),inventory(image)
assert left==right, f'Image tree differs: missing={list(left-right)[:10]}, extra={list(right-left)[:10]}'
count=0
for rel in sorted(left):
 a,b=source/rel,image/rel; x,y=a.lstat(),b.lstat()
 assert (x.st_mode,x.st_uid,x.st_gid)==(y.st_mode,y.st_uid,y.st_gid),f'Permissions or file type changed: {rel}'
 if stat.S_ISLNK(x.st_mode):
  assert os.readlink(a)==os.readlink(b),f'Symlink changed: {rel}'
 elif stat.S_ISREG(x.st_mode):
  assert x.st_size==y.st_size,f'Size changed: {rel}'
  with a.open('rb') as f,b.open('rb') as g:
   assert hashlib.file_digest(f,'sha256').digest()==hashlib.file_digest(g,'sha256').digest(),f'Content changed: {rel}'
  if 'security.capability' in os.listxattr(a):
   assert os.getxattr(a,'security.capability')==os.getxattr(b,'security.capability'),f'File capabilities changed: {rel}'
  count+=1
 elif stat.S_ISCHR(x.st_mode) or stat.S_ISBLK(x.st_mode):
  assert x.st_rdev==y.st_rdev,f'Device changed: {rel}'
print(f'Compressed image readback: {count} regular files verified, permissions and symlinks preserved.')

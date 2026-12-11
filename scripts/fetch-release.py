#!/usr/bin/env python3
import hashlib, json, os, pathlib, sys, urllib.request, subprocess, re, gzip
ref, directory = sys.argv[1:]
out = pathlib.Path(directory)
headers={'Accept':'application/vnd.github+json','User-Agent':'Borzux-build'}
if os.getenv('GH_TOKEN'): headers['Authorization']='Bearer '+os.environ['GH_TOKEN']
url='https://api.github.com/repos/pithings/unkernel/releases/tags/'+ref
with urllib.request.urlopen(urllib.request.Request(url,headers=headers),timeout=45) as r: release=json.load(r)
assets={a['name']:a for a in release['assets']}
print('Release assets:', ', '.join(assets),flush=True)
required=('unkernel.wasm','debian.erofs','alpine.erofs','distros.json')
optional=('virgl.mjs','virgl.wasm','kwvk-naga.wasm')
def fetch(name):
 a=assets[name]; target=out/name
 subprocess.run(['curl','--fail','--location','--retry','3','--silent','--show-error',a['browser_download_url'],'-o',str(target)],check=True)
 if target.stat().st_size != a['size']: raise RuntimeError('Size mismatch: '+name)
 with target.open('rb') as f: digest=hashlib.file_digest(f,'sha256').hexdigest()
 if a.get('digest') and a['digest'] != 'sha256:'+digest: raise RuntimeError('Digest mismatch: '+name)
 if not a.get('digest'): print('No GitHub digest supplied for',name,flush=True)
 print(name,digest,flush=True)
for n in required+optional:
 if n in assets: fetch(n)
# Keep the exact compressed boot variants published for this release.
variants=sorted(n for n in assets if re.fullmatch(r'unkernel(?:-[a-zA-Z0-9_-]+)?\.wasm\.gz',n))
if 'unkernel-up.wasm.gz' not in variants: raise SystemExit('Missing pinned UP kernel asset')
for n in variants:
 fetch(n)
 with gzip.open(out/n,'rb') as f:
  if f.read(4)!=b'\x00asm': raise RuntimeError('Invalid compressed WASM: '+n)
# Some releases provide the kernel/renderers inside their npm tarball.
missing=[n for n in ('unkernel.wasm',)+optional if not (out/n).exists()]
if missing:
 import tarfile
 candidates=[n for n in assets if n.endswith('.tgz') and 'unkernel' in n]
 if len(candidates)==1:
  fetch(candidates[0])
  with tarfile.open(out/candidates[0]) as t:
   for n in missing:
    members=[m for m in t.getmembers() if m.isfile() and m.name.endswith('/dist/'+n)]
    if len(members)==1:
     with t.extractfile(members[0]) as src,(out/n).open('wb') as dst:
      import shutil; shutil.copyfileobj(src,dst)
for n in required:
 if not (out/n).is_file() or (out/n).stat().st_size==0: raise SystemExit('Missing required release asset: '+n)

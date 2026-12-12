import hashlib,json,pathlib,sys
p=pathlib.Path(sys.argv[1]); files={}
for f in sorted(p.iterdir()):
 if f.is_file() and f.name!='system-manifest.json':
  with f.open('rb') as s: digest=hashlib.file_digest(s,'sha256').hexdigest()
  files[f.name]={'size':f.stat().st_size,'sha256':digest}
(p/'system-manifest.json').write_text(json.dumps({'system_version':'0.1.5-alpha','upstream_ref':sys.argv[2],'distro':'debian','files':files},indent=2)+'\n')

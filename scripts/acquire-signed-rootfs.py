#!/usr/bin/env python3
"""Download signed upstream archives without extracting or executing guest code."""
import hashlib, json, pathlib, subprocess, sys, tempfile
catalog = json.loads((pathlib.Path(__file__).resolve().parents[1]/"distros/catalog.json").read_text())
distro, directory = sys.argv[1:]
entry = next(d for d in catalog["distros"] if d["id"] == distro and d["type"] == "tar")
out = pathlib.Path(directory)
out.mkdir(parents=True, exist_ok=True)
def run(*args):
    subprocess.run(args, check=True)
def download(url, file):
    run("curl", "--fail", "--location", "--proto", "=https", "--proto-redir", "=https", "--retry", "3", "--output", str(file), url)
def digest(file):
    with file.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()
with tempfile.TemporaryDirectory() as work:
    work = pathlib.Path(work)
    name = entry["source"].rsplit("/",1)[1]
    archive = work / name
    sig = work / "signature"
    download(entry["source"], archive)
    download(entry["signature"], sig)
    if distro == "archlinux":
        home = work / "gnupg"
        home.mkdir(mode=0o700)
        gpg = ["gpg", "--batch", "--homedir", str(home)]
        fingerprint = entry["fingerprint"]
        run(*gpg, "--keyserver", "hkps://keyserver.ubuntu.com", "--recv-keys", fingerprint)
        keys = subprocess.check_output(gpg+["--with-colons","--fingerprint","--list-keys",fingerprint],text=True)
        if fingerprint not in [line.split(":")[9] for line in keys.splitlines() if line.startswith("fpr:")]:
            raise SystemExit("Incorrect signing key fingerprint")
        run(*gpg,"--export-options","export-minimal","--output",str(work/"trusted.gpg"),"--export",fingerprint)
        run("gpgv","--keyring",str(work/"trusted.gpg"),str(sig),str(archive))
        signer = fingerprint
    elif distro == "void":
        sums = work / "sha256sum.txt"
        download(entry["checksums"], sums)
        run("minisign","-V","-P",entry["minisign"],"-x",str(sig),"-m",str(sums))
        # Accept GNU and BSD checksum formats, requiring exact basename.
        import re
        matches = []
        for line in sums.read_text().splitlines():
            m = re.fullmatch(r"([0-9a-fA-F]{64})\s+\*?(.+)", line.strip())
            if m and pathlib.PurePosixPath(m[2]).name == name:
                matches.append(m[1])
            m = re.fullmatch(r"SHA256 \((.+)\) = ([0-9a-fA-F]{64})", line.strip())
            if m and pathlib.PurePosixPath(m[1]).name == name:
                matches.append(m[2])
        if not matches:
            print("Signed checksum entries:", sums.read_text(), flush=True)
        if len(matches)!=1 or digest(archive)!=matches[0].lower():
            raise SystemExit("Signed archive checksum mismatch: matches="+str(matches)+" computed="+digest(archive))
        signer = entry["minisign"]
    else:
        raise SystemExit("Unsupported archive source")
    manifest = {"schema":1,"distro":distro,"architecture":"arm64","source":entry["source"],"signer":signer,"signature_verified":True,"file":name,"size":archive.stat().st_size,"sha256":digest(archive),"boot_validated":False}
    import shutil
    shutil.move(str(archive),str(out/name))
    shutil.copyfile(sig,out/"upstream.signature")
    if distro=="void":
        shutil.copyfile(sums,out/"sha256sum.txt")
    (out/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")

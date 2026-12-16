#!/usr/bin/env python3
"""Acquire official ARM64 OCI rootfs inputs, not boot-certified Borzux images."""
import hashlib, json, pathlib, subprocess, sys
root = pathlib.Path(__file__).resolve().parents[1]
catalog = json.loads((root / "distros/catalog.json").read_text())
distro, destination = sys.argv[1:]
entry = next(e for e in catalog["distros"] if e["id"] == distro)
if entry["type"] != "oci":
    raise SystemExit("This source requires a separately verified upstream tarball/signature; no unchecked download.")
out = pathlib.Path(destination)
out.mkdir(parents=True, exist_ok=True)
def run(*args):
    return subprocess.check_output(args, text=True).strip()
# Pull by platform, then export by immutable local image ID, never execute guest code.
run("docker", "pull", "--platform=linux/arm64", entry["source"])
info = json.loads(run("docker", "image", "inspect", entry["source"]))[0]
if info["Architecture"] != "arm64" or info["Os"] != "linux" or not info["RepoDigests"]:
    raise SystemExit("Unexpected platform or missing registry digest")
cid = run("docker", "create", "--platform=linux/arm64", info["Id"], "/bin/true")
try:
    target = out / (distro + "-arm64.tar")
    subprocess.run(["docker", "export", "-o", str(target), cid], check=True)
finally:
    subprocess.run(["docker", "rm", cid], check=True)
with target.open("rb") as f:
    digest = hashlib.file_digest(f, "sha256").hexdigest()
(out / "manifest.json").write_text(json.dumps({"schema":1,"distro":distro,"architecture":"arm64","source":entry["source"],"registry_digests":info["RepoDigests"],"image_id":info["Id"],"file":target.name,"size":target.stat().st_size,"sha256":digest,"boot_validated":False},indent=2)+"\n")

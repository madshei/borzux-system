#!/usr/bin/env python3
"""Fetch only the pinned Borzux-owned successful kernel build; fail closed."""
import hashlib, json, pathlib, subprocess, sys
ref, directory = sys.argv[1:]
repo = "madshei/borzux-kernel"
run = "49734415183"
out = pathlib.Path(directory)
meta = json.loads(subprocess.check_output(["gh", "api", f"repos/{repo}/actions/runs/{run}"]))
if meta["head_sha"] != ref or meta["conclusion"] != "success":
    raise SystemExit("Pinned Borzux Kernel build is not successful for the expected commit")
subprocess.run(["gh", "run", "download", run, "--repo", repo, "--name", "Borzux-Kernel-v0.1.0-alpha", "--dir", str(out)], check=True)
manifest = json.loads((out / "borzux-kernel-manifest.json").read_text())
if manifest["source"] != ref or manifest["abi"] != 6:
    raise SystemExit("Unexpected kernel source or ABI")
required = ("unkernel.wasm", "unkernel-up.wasm.gz", "unkernel-smp.wasm.gz", "debian.erofs", "alpine.erofs", "distros.json")
for name in required:
    if name not in manifest["files"]:
        raise SystemExit("Missing required kernel asset: " + name)
for name, record in manifest["files"].items():
    if pathlib.Path(name).name != name or name in (".", ".."):
        raise SystemExit("Unsafe manifest path")
    p = out / name
    if not p.is_file() or p.is_symlink() or p.stat().st_size != record["size"]:
        raise SystemExit("Invalid asset: " + name)
    with p.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != record["sha256"]:
            raise SystemExit("Digest mismatch: " + name)

#!/usr/bin/env python3
"""Fetch only the pinned Borzux-owned successful kernel build; fail closed."""
import hashlib, json, pathlib, subprocess, sys, os, time
ref, directory = sys.argv[1:]
repo = "madshei/borzux-kernel"
out = pathlib.Path(directory)
# Resolve only the exact pinned commit in the dedicated workflow. Never
# silently consume latest/main or an artifact from a different source.
deadline = time.monotonic() + int(os.environ.get("BORZUX_KERNEL_WAIT_SECONDS", "0"))
while True:
    response = json.loads(subprocess.check_output([
        "gh", "api", f"repos/{repo}/actions/workflows/borzux-build.yml/runs?head_sha={ref}&branch=v0.1.0-alpha&per_page=30"
    ]))
    runs = [r for r in response["workflow_runs"] if r["head_sha"] == ref]
    successful = [r for r in runs if r["status"] == "completed" and r["conclusion"] == "success"]
    if successful:
        run = str(successful[0]["id"])
        break
    if runs and all(r["status"] == "completed" for r in runs):
        raise SystemExit("Pinned Borzux Kernel CI failed: " + str([(r["id"], r["conclusion"]) for r in runs]))
    if time.monotonic() >= deadline:
        raise SystemExit("No successful build for pinned Borzux Kernel commit " + ref)
    print("Waiting for pinned Borzux Kernel CI: " + ref, flush=True)
    time.sleep(60)
meta = json.loads(subprocess.check_output(["gh", "api", f"repos/{repo}/actions/runs/{run}"]))
if meta["head_sha"] != ref or meta["conclusion"] != "success":
    raise SystemExit("Pinned Borzux Kernel build is not successful for the expected commit")
print("Using verified kernel CI run " + run, flush=True)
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

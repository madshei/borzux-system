### Kernel CI dependency
System v0.1.7-alpha pins Borzux Kernel commit `5164cd981975274d0a8d585191bad15662a5eaa9`. The build resolves a successful run of the dedicated kernel workflow for exactly that commit, verifies source, ABI, asset lengths and SHA-256, and may wait up to 90 minutes in CI. A failed kernel build is not accepted. The optional BORZUX_KERNEL_TOKEN must have read access to kernel Actions artifacts if the default token cannot download them.

# Borzux System 0.1.7-alpha — independent kernel migration

Build inputs: Borzux Kernel Actions run 49734415183, commit `7e8d9eec0ab1057c2c787c445eeb714cc101fe9d`. The build refuses an unsuccessful run or mismatched manifest/ABI. It never falls back to Unkernel releases. System 0.1.6 remains the existing OS baseline until integration passes. The original source attribution and licenses remain applicable.

## Previous version documentation

<p align="center"><img src="docs/borzux-icon.png" width="120" alt="Borzux OS"></p>

# Borzux System
**Beyond the Kernel** — custom Debian ARM64 system image for Borzux OS.

Version: `0.1.6-alpha` (experimental build pipeline). Android consumer: [Borzux OS](https://github.com/madshei/borzux-os), v0.2.7 RC6-dev1. Upstream: [Unkernel](https://github.com/pithings/unkernel), pinned in `upstream-ref.txt`.

## RC6-dev1 • Debian accounts and device diagnostics

Build System v0.1.6-alpha first on the ARM64 workflow. Set BORZUX_SYSTEM_ARTIFACT_ID and BORZUX_SYSTEM_SHA256 in the OS repository to the new Actions artifact ID and ZIP digest, keeping the existing token secret. Then build OS v0.2.7-rc6-dev1 (versionCode 14). Keep the signing key, runtime origin and data disk. Back up before testing upgrades. Older overlays may mask image files.

After signing in with the primary account, run `borzux-users` in a Debian terminal without sudo. The Android Linux users button copies this command. Option 1 runs Debian adduser, option 2 runs sudo passwd for an existing secondary account, option 3 opens su - with the target password and option 4 changes your own password. Use lowercase account names. No automatic sudo grant or passwordless login. An account created by useradd may lack a home. Changing a password does not create one. Review locked accounts before setting a password.

Test on a disposable disk. Create a second user, verify whoami, id, pwd and echo "$HOME" inside its shell, then exit and verify the original identity. Cold boot and check borzux-users --list. Glass login, kwtty and Wayland remain bound to UID 1000. A secondary shell does not switch the desktop or provide isolation from the primary session.

In Developer tools, copy the guest diagnostics command and run it inside Debian. Compare nproc and CPU online against requested CPUs, check /proc/swaps and inspect arecord -l. Device enumeration does not record audio or confirm microphone delivery. The native microphone bridge remains pending.

Local checks used fixtures. Android build, ARM64 image, real PAM, upgrade and device behavior require CI/device verification.

## Build
Push the repository to GitHub. Actions → Borzux System → latest run → Artifacts → Borzux-System-v0.1.6-alpha. Public GitHub-hosted ARM64 runner `ubuntu-24.04-arm` is required. No Android SDK needed. Build downloads upstream assets, mounts the pristine Debian EROFS image, installs ARM64 packages using Debian APT in a native ARM64 chroot, bundles Oh My Zsh, then creates a new EROFS image labelled `kwroot`. It validates the new image and emits SHA-256 metadata. No kernel compilation or modification is performed.

Local alternative on a disposable ARM64 Linux build machine with erofs-utils, git, curl, Python 3.11+ and root loop mount support:

```sh
bash tests/test-session.sh
sudo bash scripts/build-system.sh
```

Optional `OMZ_REF` can select an exact Git commit via `sudo --preserve-env=OMZ_REF`. By default the upstream default branch commit is resolved at build time and recorded; this is not a reproducible lock yet. The Debian package repositories also change over time. The remote shell installer is deliberately not executed as root; its framework is bundled directly and configured locally. No first-boot network requirement is introduced for Zsh.

## Output
- `debian.erofs`: customized Debian image
- `alpine.erofs`, `unkernel*.wasm*`, optional renderers: unchanged upstream assets
- `upstream-distros.json`: original metadata for reference ONLY, **not valid for the modified Debian image**
- `system-manifest.json`: SHA-256 and size for generated bundle
- `oh-my-zsh.commit`: selected framework commit

## RC6-dev1 integration and account policy

The image sets `LOGIN_KEEP_USERNAME yes`, `LOGIN_RETRIES 3` and `FAIL_DELAY 3`. The real ARM64 PTY test now includes an incorrect password followed by a correct password in the same login process. PID1 continues to respawn the fixed primary account and emits `BORZUX_LOGIN_REQUIRED <name>` before each console login. This is presentation metadata only; the existing PAM session marker remains authoritative for guest service readiness.

Use branch `v0.1.6-alpha` for this image and `v0.2.7-rc6-dev1` for the Android consumer. Pin the exact Actions ZIP SHA-256 and Artifact ID in Android repository Variables. The kernel remains pinned to the same upstream release; LZ4HC compression is enabled for Debian EROFS. CI mounts and reads the compressed image, checks content, ownership, permissions and capabilities, and rejects an image not smaller than RC1 (267280384 bytes).

The account migration runs before `kw/rc` (which starts the Wayland relay). UID 1000, its Home and supplementary groups are preserved. The real Debian PAM login is used on cold boots after a password exists, and the kwtty service waits for a successful login. The initial `user` bootstrap remains accessible only until a password is set. The migration removes the dedicated passwordless sudo rule only after renaming succeeds. Logs are root-only at `/var/lib/borzux-account/migration.log`. Recovery does not merge or delete conflicting accounts. This is not a disk-encryption feature and it does not re-lock a suspended authenticated session.

Preserve `dev.madshei.unkernel`, origin `http://127.0.0.1:18765`, signing identity and distro key `debian`. Older writable overlays can mask new init or PAM files. Test a clean installation first and upgrades separately; back up files, and never delete an existing data disk to force migration. APT sources on existing user overlays are not rewritten. TV mode and the streaming native microphone bridge are not part of this system release.

## RC6-dev1 locale
The image sets LANG=C.UTF-8 in /etc/environment and /etc/default/locale. A system Zsh startup helper selects UTF-8 if the effective character locale is C or POSIX. Other explicit locales and user configuration are retained. The ARM64 build checks the locale and a renamed user shell; device rendering still needs validation.

## Verification
Local fixture tests cover README replacement, backup, preservation of edited README and zshrc, and repeat-run safety. Build script checks native architecture, init, distro identity, package executables and final EROFS contents. Actual upstream retrieval, ARM64 chroot, image build and boot have not been tested in the authoring environment. CI may expose upstream image layout or toolchain assumptions (including existing CA bundle). Do not advertise a working system release until device tests pass.

## Licensing
Unkernel and Debian remain separate upstream projects. Keep upstream attribution and license notices. Debian packages, Linux kernel, Oh My Zsh and other components have their respective licenses. This repository provides build scripts, not a claim of ownership of upstream code. Before public binary distribution, audit the exact bundle, collect applicable license notices and provide corresponding source/build materials as required. CI artifacts are experimental and not a production release; distribution obligations still apply to shared artifacts.

In loving memory of my brother.

Created by Madshei. Powered by Unkernel.

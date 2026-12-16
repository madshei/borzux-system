# Borzux Distro Factory — H2 intake
Seven official ARM64 sources in catalog.json, in product priority order.
OCI intake resolves the official registry tag at build time, records registry digest, image ID and SHA-256 of exported rootfs. Tags are discovery inputs, not reproducible release pins. No guest code executes. OCI export is raw input, not a bootable image, and not a signed publisher attestation.
Arch Linux ARM and Void require upstream tarball and signature verification (pending); no unchecked tarball downloads. Debian, Alpine, Fedora, Kali, Ubuntu are acquired in separate CI jobs; availability and platform must pass CI. Ubuntu is last in product integration priority, regardless of parallel intake.
RootFS archives are stored as temporary GitHub Actions artifacts (30 days), not committed to Git. Future verified releases will pin upstream digests, build EROFS with Borzux init/account integration and test real guest boots, package manager, shutdown and persistence. Existing System 0.1.7-alpha remains unchanged.

Signed archive intake: Arch pins full official GPG fingerprint; Void pins the 20250202 release-specific public minisign key and signed SHA-256 list. Sources: https://archlinuxarm.org/about/downloads and https://voidlinux.org/news/2025/02/new-images.html. Both fail closed, do not extract or execute archives, and preserve signature evidence. CI pending. The dated Void image is an intake snapshot, not an up-to-date installed system.

## Alpine compatibility qualification
Use the already independently built Alpine EROFS from kernel artifact 16975161798, pinned ZIP digest and matching SDK source. Run real offline guest and online signed apk tests. Separate from official OCI raw intake. Does not certify Android UI or persistent data; those remain H2 gates.

## Revised H2 qualification order
Owner requests Debian, Alpine, Kali, Ubuntu, then remaining Arch/Fedora/Void (product priority remains distinct). Shared APT family builder uses pinned official OCI intake archives and the pinned kernel PID1/shutdown adapters, native ARM64 EROFS, actual offline boot and online APT tests. Qualification only: temporary passwordless CI account, no production authentication or persistence certification, no APK integration yet. CI pending.

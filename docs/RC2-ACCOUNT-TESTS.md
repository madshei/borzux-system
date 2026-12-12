# RC2 system acceptance

The original failure was a live UID 1000 process during `usermod`. Migration is now before the upstream rc/Wayland boot step. Read-only base image and permanent overlay are already mounted by the kernel initramfs. The preparatory script verifies the numeric account route and modifies the pinned Wayland launcher in the writable overlay only. It refuses to kill arbitrary user processes.

Local tests passed: simulated migration success, groupmod failure rollback, conflict rejection, boot-order anchors, Wayland numeric routing, PAM hook authorization and session marker, original README session fixtures. A separate disposable x86_64 chroot with actual shadow tools verified UID/GID, Home and supplementary groups. A minimal real PAM stack verified wrong/correct passwords with the production gate. Actual ARM64 image chroot tests, compressed EROFS readback and kernel boot are not locally verified; CI runs the first two, Android device test runs the last one.

The ARM64 CI test uses an isolated copy of the image, private PID and mount namespaces, a synthetic test account and synthetic password. Nothing from that test is shipped in the guest image. Full image integrity checking compares the mounted compressed filesystem to the original build tree and retains file capabilities. System manifest hashes are produced only after successful checks.

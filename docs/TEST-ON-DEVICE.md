# Acceptance gates (after Android integration)
1. Backup the guest data; do not uninstall or reset existing app.
2. Test new installation offline, then upgrade separately using identical signing key.
3. Run `uname -a`, `hostname`, `echo $SHELL`, `ps -p $$`, `zsh --version`, `cat /etc/apt/sources.list` and inspect README in home.
4. Check `apt update` online, install and run nano; ensure no repeated Oh My Zsh downloads.
5. Create marker, sync, clean shutdown, restart offline and verify marker and installed packages.
6. Confirm edited README and zshrc survive restart; check dmesg and mount.
7. Verify app catalog, desktop, RAM/disk settings and CPU capability separately in Android app.

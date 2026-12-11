#!/bin/sh
# Per-user initialization; never replace an unknown README or user configuration.
set -eu
[ -n "${HOME:-}" ] && [ -d "$HOME" ] || exit 0
base=${BORZUX_SHARE:-/usr/share/borzux}
state="$HOME/.local/share/borzux"
mkdir -p "$state"
[ ! -L "$state" ] || exit 1
[ ! -e "$state/system-v010" ] || exit 0
# Exact fingerprints are captured from the pristine upstream image at build time.
for name in README README.md README.txt; do
 f="$HOME/$name"
 [ -f "$f" ] && [ ! -L "$f" ] || continue
 digest=$(sha256sum "$f" | cut -d ' ' -f1)
 if grep -Fqx "$digest" "$base/upstream-readme.sha256"; then
  backup="$f.unkernel.bak"
  [ ! -e "$backup" ] && [ ! -L "$backup" ] || continue
  (set -C; cat "$f" > "$backup")
  tmp=$(mktemp "$HOME/.borzux-readme.XXXXXX")
  cat "$base/README.md" > "$tmp"
  chmod 644 "$tmp"; mv -f "$tmp" "$f"
 fi
done
if [ ! -e "$HOME/README.md" ] && [ ! -L "$HOME/README.md" ] && [ ! -e "$HOME/README" ] && [ ! -L "$HOME/README" ] && [ ! -e "$HOME/README.txt" ] && [ ! -L "$HOME/README.txt" ]; then
 (umask 022; set -C; cat "$base/README.md" > "$HOME/README.md")
fi
if [ ! -e "$HOME/.zshrc" ] && [ ! -L "$HOME/.zshrc" ]; then
 (umask 022; set -C; cat "$base/zshrc" > "$HOME/.zshrc")
fi
(umask 077; set -C; printf '%s\n' '0.1.0-alpha' > "$state/system-v010")
printf '\nBorzux OS — Beyond the Kernel\nBuilt on Debian · Powered by Unkernel\n\n'

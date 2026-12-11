#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export HOME="$t/home" BORZUX_SHARE="$t/share"
mkdir -p "$HOME" "$BORZUX_SHARE"
cp guest/{README.md,zshrc} "$BORZUX_SHARE/"
printf 'original unkernel\n' > "$HOME/README.txt"
sha256sum "$HOME/README.txt" | cut -d ' ' -f1 > "$BORZUX_SHARE/upstream-readme.sha256"
sh guest/session.sh
cmp "$HOME/README.txt" guest/README.md
grep -qx 'original unkernel' "$HOME/README.txt.unkernel.bak"
[ -f "$HOME/.zshrc" ]
printf 'personal\n' > "$HOME/README.txt"
sh guest/session.sh
grep -qx personal "$HOME/README.txt"
rm -rf "$HOME"; mkdir "$HOME"; printf 'custom\n' > "$HOME/README.md"; printf 'custom zsh\n' > "$HOME/.zshrc"
sh guest/session.sh
grep -qx custom "$HOME/README.md"; grep -qx 'custom zsh' "$HOME/.zshrc"
echo 'Session migration fixtures passed'

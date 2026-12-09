#!/usr/bin/env bash
# test.sh - check CardSweep on a throwaway FAT32 disk image (never on a real card).
# What:    makes a 64 MB FAT32 image, fills it with update_file.tar, a normal folder and every kind of macOS hidden file,
#          runs "SDClean --clean-eject", re-attaches the image read-only and checks what is left.
# Reads:   build/CardSweep.app (run ./build.sh first), or the binary given as $1
# Writes:  a temporary folder from mktemp, deleted at the end; mounts and ejects the image.
# Deploy:  not deployed; run by hand.
set -euo pipefail
cd "$(dirname "$0")"
bin="${1:-$PWD/build/CardSweep.app/Contents/MacOS/cardsweep}"
tmp=$(mktemp -d); trap 'hdiutil detach -quiet "$tmp/mnt" 2>/dev/null || true; rm -rf "$tmp"' EXIT
hdiutil create -quiet -size 64m -fs "MS-DOS FAT32" -volname SWEEPTEST -layout MBRSPUD "$tmp/card.dmg"
vol=$(hdiutil attach "$tmp/card.dmg" | awk -F'\t' '/Volumes/{print $NF}')
head -c 1000000 /dev/urandom > "$vol/update_file.tar"; sum=$(md5 -q "$vol/update_file.tar")
mkdir -p "$vol/sub/deeper" "$vol/.Trashes/501" "$vol/.Spotlight-V100/Store-V2" "$vol/.keepme"
for f in ._update_file.tar .DS_Store sub/._a sub/deeper/.DS_Store sub/deeper/._b; do echo x > "$vol/$f"; done
echo keep > "$vol/sub/readme.txt"; echo keep > "$vol/.keepme/f"; ln -s / "$vol/sub/link"
"$bin" --clean-eject "$vol"
mkdir "$tmp/mnt"; hdiutil attach -quiet -readonly -nobrowse -mountpoint "$tmp/mnt" "$tmp/card.dmg"
left=$(cd "$tmp/mnt" && find . | sort)
printf 'left on the card:\n%s\n' "$left"
fail=0
for want in ./update_file.tar ./sub/readme.txt ./.keepme/f ./sub/link; do grep -qx "$want" <<<"$left" || { echo "FAIL: $want is gone"; fail=1; }; done
[ "$(md5 -q "$tmp/mnt/update_file.tar")" = "$sum" ] || { echo "FAIL: update_file.tar changed"; fail=1; }
if grep -E '/\._|\.DS_Store|\.Trashes|\.Spotlight-V100|\.fseventsd' <<<"$left"; then echo "FAIL: hidden files left"; fail=1; fi
[ $fail = 0 ] && echo PASS
exit $fail

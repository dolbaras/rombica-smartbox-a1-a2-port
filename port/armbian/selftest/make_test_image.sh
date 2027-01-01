#!/bin/bash
# Turn a built Armbian image into a self-testing card image (developer tool, never released):
#   * the self-test service runs once and writes /boot/selftest.txt, then reboots;
#   * the boot menu starts Armbian once for this <run id> (U-Boot variable rombica_test), every
#     later boot behaves as usual (Android after the timeout);
#   * panic=10: a failed boot (no root file system, kernel panic) reboots instead of hanging.
# usage: sudo make_test_image.sh <armbian.img> <out_test.img> <run id>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
[ $# = 3 ] || { sed -n 2,8p "$0"; exit 1; }
cp --sparse=always "$1" "$2"
L=$(losetup -fP --show "$2"); R=$(mktemp -d); W=$(mktemp -d)
cleanup() { set +e; mountpoint -q "$R/boot" && umount "$R/boot"; mountpoint -q "$R" && umount "$R"; losetup -d "$L"; rmdir "$R"; rm -rf "$W"; }
trap cleanup EXIT
mount "${L}p2" "$R"; mount "${L}p1" "$R/boot"
install -m 755 "$HERE/rombica-selftest.sh" "$R/usr/local/sbin/rombica-selftest.sh"
install -m 644 "$HERE/rombica-selftest.service" "$R/etc/systemd/system/rombica-selftest.service"
ln -s ../rombica-selftest.service "$R/etc/systemd/system/multi-user.target.wants/rombica-selftest.service"
grep -q '^APPEND=' "$R/boot/uEnv.txt"
sed -i '/^APPEND=/ s/$/ panic=10/' "$R/boot/uEnv.txt"
# the one-shot choice goes in front of the line that acts on the choice
awk -v id="$3" '/^if test "\$\{choice\}" = "android"/ {
    print "if test \"${rombica_test}\" != \"" id "\"; then setenv rombica_test " id "; saveenv; setenv choice armbian; fi;" } { print }' \
    "$R/boot/s905_autoscript.cmd" > "$W/s905_autoscript.cmd"
grep -q rombica_test "$W/s905_autoscript.cmd"
cp "$W/s905_autoscript.cmd" "$R/boot/s905_autoscript.cmd"
mkimage -A arm64 -O linux -T script -C none -n "Rombica self-test" -d "$W/s905_autoscript.cmd" "$R/boot/s905_autoscript" >/dev/null
rm -f "$R/boot/selftest.txt"
echo "test image $2 (run id $3)"

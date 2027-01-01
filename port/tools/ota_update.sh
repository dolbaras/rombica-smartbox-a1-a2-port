#!/bin/bash
# Install an OTA package of the port on a running box over adb (developer tool, and the way from
# port v1.4 and earlier, which has no update screen): /data is kept. The package goes to /cache,
# the recovery is told to install it and the box reboots; the recovery checks the signature
# (v1.4 and earlier: packages signed with the AOSP test key, ota/make_ota.py --testkey; v1.5 and
# later: the port's key), writes the partitions and starts Android again.
# usage: ADB_SERIAL=<serial of the box> ota_update.sh <rombica_..-ota.zip>
set -euo pipefail
source "$(dirname "$0")/box_adb.sh"
[ $# = 1 ] && [ -f "$1" ] || { sed -n 2,8p "$0"; exit 1; }
ZIP="$(realpath "$1")"
box_check || exit 1
adb root >/dev/null; sleep 2
box_check || exit 1      # adb root restarts adbd: the same device must come back
size=$(stat -c %s "$ZIP")
free=$(adb shell 'rm -f /cache/rombica-update.zip; df -k /cache | tail -n 1' | awk '{print $4}')
[ $((free * 1024)) -gt "$size" ] || { echo "not enough room in /cache: $free KiB free, $size bytes needed"; exit 1; }
adb push "$ZIP" /cache/rombica-update.zip
[ "$(adb shell 'sha1sum /cache/rombica-update.zip' | cut -c1-40)" = "$(sha1sum "$ZIP" | cut -c1-40)" ] ||
    { echo "the copy on the box differs from the file"; exit 1; }
box_check || exit 1
adb shell 'mkdir -p /cache/recovery && echo "--update_package=/cache/rombica-update.zip" > /cache/recovery/command && sync'
adb reboot recovery
echo "rebooting into the recovery; when Android is back: adb shell cat /cache/recovery/last_install"

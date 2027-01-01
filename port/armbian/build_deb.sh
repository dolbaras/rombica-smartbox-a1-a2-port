#!/bin/bash
# Build the Debian packages of the port for Armbian: everything the port adds to ophub's image, so
# that images and updates (apt, publish_apt.sh) come from the same files.
#   rombica-a2-support   kernel image, DTBs, boot menu, kernel modules (Wi-Fi, front LED), firmware, network,
#                        sound route defaults, remotes, the port's apt source
#   rombica-a2-desktop   mouse mode, LED window, YouTube with hardware H.264, browser and display setup
# usage: build_deb.sh <out_dir>      version: port/VERSION
# env:   KERNEL_IMAGE  the kernel built by build_kernel.sh (default: build/armbian/kernel-out/zImage)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$(realpath -m "$1")"; mkdir -p "$OUT"
VERSION="$(cat "$HERE/../VERSION")"
KVER=6.18.51-ophub
REPO=https://raw.githubusercontent.com/dolbaras/rombica-smartbox-a1-a2-roms/apt
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
# time of the sources in the packages (the VERSION file when git refuses, as under sudo)
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$HERE" log -1 --format=%ct 2>/dev/null || stat -c %Y "$HERE/../VERSION")}"
f() { install -D -m "${3:-644}" "$HERE/$1" "$P/$2"; }        # f <source> <path in package> [mode]

# ---- support
P="$W/support"
KERNEL_IMAGE="${KERNEL_IMAGE:-$HERE/../../build/armbian/kernel-out/zImage}"
grep -q -a "Linux version $KVER " "$KERNEL_IMAGE" || { echo "no kernel $KVER at $KERNEL_IMAGE: run build_kernel.sh"; exit 1; }
install -D -m 644 "$KERNEL_IMAGE" "$P/usr/share/rombica/boot/zImage"
for d in meson-gxl-s905l2-rombica-a2 meson-gxl-s905x-rombica-a1 meson-gxl-s905x-rombica-a2-ap6181; do
    f "$d.dtb" "usr/share/rombica/boot/dtb/$d.dtb"
done
for b in s905_autoscript s905_autoscript.cmd bootmenu.bmp bootmenu_android.bmp bootmenu_armbian.bmp; do
    f "bootmenu/$b" "usr/share/rombica/boot/$b"
done
f deb/rombica-boot-install usr/sbin/rombica-boot-install 755
# Wi-Fi: AP6181 nvram and the Android firmware 5.90.195 (linux-firmware's 5.90.247 stops passing the
# WPA handshake), patched brcmfmac (OOB interrupt without wake), front LED driver
f "brcmfmac43362-sdio.rombica,smartbox-a2.txt" "usr/lib/firmware/brcm/brcmfmac43362-sdio.rombica,smartbox-a2.txt"
install -D -m 644 "$HERE/../../device_info/wifi_40181/fw_bcm40181a2.bin" \
    "$P/usr/lib/firmware/brcm/brcmfmac43362-sdio.rombica,smartbox-a2.bin"
mkdir -p "$P/usr/lib/modules/$KVER/updates"
cp -r "$HERE/modules/$KVER/." "$P/usr/lib/modules/$KVER/updates/"
chmod -R u=rwX,go=rX "$P/usr/lib/modules"
f files/90-rombica-led.rules usr/lib/udev/rules.d/90-rombica-led.rules
f led.conf etc/rombica-led/led.conf 664
f files/90-rombica-wifi.conf etc/NetworkManager/conf.d/90-rombica-wifi.conf
f files/80-multihome.conf etc/sysctl.d/80-multihome.conf
f files/90-zram.conf etc/sysctl.d/90-zram.conf
f rombica_a2.toml etc/rc_keymaps/rombica_a2.toml
f usb-gadget usr/sbin/usb-gadget 755
f usb-gadget.service usr/lib/systemd/system/usb-gadget.service
f rombica-archive-keyring.gpg usr/share/keyrings/rombica-archive-keyring.gpg
mkdir -p "$P/etc/apt/sources.list.d"
echo "deb [signed-by=/usr/share/keyrings/rombica-archive-keyring.gpg] $REPO ./" \
    > "$P/etc/apt/sources.list.d/rombica.list"
chmod 644 "$P/etc/apt/sources.list.d/rombica.list"

# ---- desktop
P="$W/desktop"
f rc-mouse usr/sbin/rc-mouse 755
f rc-mouse.service usr/lib/systemd/system/rc-mouse.service
f yt-play usr/bin/yt-play 755
f yt-play.desktop usr/share/applications/yt-play.desktop
f rombica-led-settings usr/bin/rombica-led-settings 755
f rombica-led-settings.desktop usr/share/applications/rombica-led-settings.desktop
f files/rombica-h264ify.json etc/chromium/policies/managed/rombica-h264ify.json
f files/rombica-bookmarks.json etc/chromium/policies/managed/rombica-bookmarks.json
f files/20-meson-display.conf etc/X11/xorg.conf.d/20-meson-display.conf
f files/rombica-swapfile usr/sbin/rombica-swapfile 755
f files/rombica-swapfile.service usr/lib/systemd/system/rombica-swapfile.service

# ---- control files
ctl() {          # ctl <dir> <package> <depends> <description>
    mkdir -p "$W/$1/DEBIAN"
    (cd "$W/$1" && find etc -type f ! -path 'etc/apt/*' -printf '/%p\n' | LC_ALL=C sort) > "$W/$1/DEBIAN/conffiles"
    cat > "$W/$1/DEBIAN/control" <<CTL
Package: $2
Version: $VERSION
Architecture: arm64
Maintainer: Dolbaras <dolbaras@localhost>
Depends: $3
Section: admin
Priority: optional
Installed-Size: $(du -sk --exclude=DEBIAN "$W/$1" | cut -f1)
Homepage: https://github.com/dolbaras/rombica-smartbox-a1-a2-port
Description: $4
CTL
}
ctl support rombica-a2-support "ir-keytable, python3" \
    "Rombica SmartBox A1/A2 support for Armbian (DTB, boot menu, Wi-Fi, LED, remotes)"
ctl desktop rombica-a2-desktop "rombica-a2-support (= $VERSION), python3-evdev, python3-gi, gir1.2-gtk-3.0, mpv, ffmpeg, xclip, libnotify-bin" \
    "Rombica SmartBox A1/A2 desktop additions (remote mouse mode, YouTube player, LED window)"
cat > "$W/support/DEBIAN/postinst" <<'PI'
#!/bin/sh
set -e
[ "$1" = configure ] || exit 0
[ -d /lib/modules/6.18.51-ophub ] && depmod -a 6.18.51-ophub
# the front LED window of users changes the trigger configuration
chgrp 100 /etc/rombica-led /etc/rombica-led/led.conf
chmod 2775 /etc/rombica-led
# the remotes' keymap for the infrared receiver
if [ -f /etc/rc_maps.cfg ] && ! grep -q rombica_a2.toml /etc/rc_maps.cfg; then
    { printf '# Rombica SmartBox A1/A2 remotes\nmeson-ir\t*\trombica_a2.toml\n'; cat /etc/rc_maps.cfg; } > /etc/rc_maps.cfg.rombica
    mv /etc/rc_maps.cfg.rombica /etc/rc_maps.cfg
fi
if mountpoint -q /boot; then rombica-boot-install /boot; fi
if [ -d /run/systemd/system ]; then systemctl daemon-reload; udevadm control --reload || true; fi
PI
cat > "$W/desktop/DEBIAN/postinst" <<'PI'
#!/bin/sh
set -e
[ "$1" = configure ] || exit 0
grep -q 'x-scheme-handler/ytplay=' /etc/xdg/mimeapps.list 2>/dev/null ||
    printf '[Default Applications]\nx-scheme-handler/ytplay=yt-play.desktop\n' >> /etc/xdg/mimeapps.list
systemctl enable rc-mouse.service rombica-swapfile.service >/dev/null 2>&1 || true
if [ -d /run/systemd/system ]; then systemctl daemon-reload; systemctl try-restart rc-mouse.service || true; fi
PI
chmod 755 "$W"/support/DEBIAN/postinst "$W"/desktop/DEBIAN/postinst
for p in support desktop; do
    find "$W/$p" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
    dpkg-deb --root-owner-group -Zxz --build "$W/$p" "$OUT/rombica-a2-${p}_${VERSION}_arm64.deb" >/dev/null
done
ls -l "$OUT"/*.deb

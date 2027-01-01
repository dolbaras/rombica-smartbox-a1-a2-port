#!/bin/bash
# Build the Rombica SmartBox A1/A2 Armbian image from ophub's S905L2 image (the same kernel and root
# filesystem serve both chips). Everything the port adds comes as its Debian packages (build_deb.sh),
# so installed systems update the same files with apt; the image adds the first-boot setup and, for
# the desktop variant, Xfce and Thorium.
#
# usage: sudo build_image.sh <Armbian_*_amlogic_s905l2_*_server_*.img.gz> <server|desktop> <out.img>
#   the image is for the Rombica A2 VPN0123 (S905L2); with OUT_S905X=<file> a second image is
#   written that selects the DTB of the S905X boxes (Rombica A1, A2 VPM0822; not tested)
#   env: THORIUM_DEB=<thorium-browser_*_arm64.deb>   (desktop)
#        YTDLP=<yt-dlp zipapp>                         (desktop, optional: else downloaded)
#        E2FSPROGS=<e2fsprogs >= 1.47 build dir>       (desktop, if the host's e2fsprogs are older)
# needs: root; on x86 qemu-user-static + binfmt (arm64 chroot); parted, e2fsprogs, curl, dpkg-deb
# The modules in modules/ are built for ophub's kernel 6.18.51 by build_modules.sh; another
# kernel needs them rebuilt.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BASE="$1"; VARIANT="$2"; OUT="$(realpath -m "$3")"
KVER=6.18.51-ophub
V="$(cat "$HERE/../VERSION")"                     # version of the port's packages
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
case "$VARIANT" in server|desktop) ;; *) echo "variant: server or desktop"; exit 1 ;; esac
[ -d "$HERE/modules/$KVER/brcmfmac" ] || { echo "no brcmfmac modules for $KVER"; exit 1; }
if [ "$VARIANT" = desktop ]; then
    [ -f "${THORIUM_DEB:-}" ] || { echo "set THORIUM_DEB"; exit 1; }
fi

echo "== image ($VARIANT)"
zcat "$BASE" > "$OUT"
if [ "$VARIANT" = desktop ]; then         # Xfce + Thorium need ~2.5 GB more than the server image
    truncate -s +3G "$OUT"
    parted -s "$OUT" resizepart 2 100%
fi
L=$(losetup -fP --show "$OUT")
R=$(mktemp -d)
cleanup() {
    set +e
    for m in dev/pts dev proc sys boot; do mountpoint -q "$R/$m" && umount "$R/$m"; done
    mountpoint -q "$R" && umount "$R"
    losetup -d "$L"; rmdir "$R"
}
trap cleanup EXIT
if [ "$VARIANT" = desktop ]; then
    # the image's ext4 uses features (orphan_file) that e2fsprogs older than 1.47 refuse:
    # E2FSPROGS=<built e2fsprogs source dir> when the host's are older
    E2FSCK=e2fsck; RESIZE2FS=resize2fs
    [ -n "${E2FSPROGS:-}" ] && { E2FSCK="$E2FSPROGS/e2fsck/e2fsck"; RESIZE2FS="$E2FSPROGS/resize/resize2fs"; }
    "$E2FSCK" -fy "${L}p2" >/dev/null || [ $? -le 1 ] || { echo "e2fsck failed"; exit 1; }
    "$RESIZE2FS" "${L}p2" >/dev/null
fi
mount "${L}p2" "$R"; mount "${L}p1" "$R/boot"
[ -f "$R/root/.not_logged_in_yet" ] || { echo "base image without the Armbian first-login marker"; exit 1; }

echo "== port packages"
"$HERE/build_deb.sh" "$R/tmp/rombica-debs" >/dev/null
B="$R/boot"
grep -q '^FDT=' "$B/uEnv.txt" || { echo "uEnv.txt without FDT="; exit 1; }

echo "== first-boot setup"
# sound route (HDMI + AV)
install -m 644 "$HERE/files/asound.state" "$R/var/lib/alsa/asound.state"
# the first-login wizard runs on every autologin console and the first one wins; on this box the
# HDMI screen is the console people see, so no root autologin on the serial port (UART pads)
rm -f "$R/etc/systemd/system/serial-getty@.service.d/override.conf"
echo "rombica-a2" > "$R/etc/hostname"
sed -i 's/\barmbian\b/rombica-a2/g' "$R/etc/hosts"

echo "== packages (arm64 chroot)"
for m in dev dev/pts proc sys; do mount --bind "/$m" "$R/$m"; done
mv "$R/etc/resolv.conf" "$R/etc/resolv.conf.build"; cp /etc/resolv.conf "$R/etc/resolv.conf"
CH() { chroot "$R" /usr/bin/env DEBIAN_FRONTEND=noninteractive LC_ALL=C "$@"; }
# only Debian's package lists: everything installed here comes from Debian and the port's .debs, and
# the build does not depend on Armbian's mirror
CH apt-get update -q -o Dir::Etc::sourcelist=sources.list.d/debian.sources -o Dir::Etc::sourceparts=- \
    -o Acquire::http::Timeout=60 -o Acquire::Retries=3 >/dev/null
CH apt-get install -y -q --no-install-recommends "/tmp/rombica-debs/rombica-a2-support_${V}_arm64.deb" >/dev/null
CH rombica-boot-install /boot meson-gxl-s905l2-rombica-a2.dtb
# zram swap is Armbian's (armbian-zram-config): only choose zstd and a priority above the swap file
sed -i 's/^# SWAP_ALGORITHM=.*/SWAP_ALGORITHM=zstd/; s/^# SWAP_PRIORITY=.*/SWAP_PRIORITY=100/' "$R/etc/default/armbian-zram-config"
[ "$(grep -c -x -e 'SWAP_ALGORITHM=zstd' -e 'SWAP_PRIORITY=100' "$R/etc/default/armbian-zram-config")" = 2 ] ||
    { echo "armbian-zram-config: settings not found"; exit 1; }
if [ "$VARIANT" = desktop ]; then
    echo "== desktop"
    CH apt-get install -y -q --no-install-recommends \
        xserver-xorg xinit libgl1-mesa-dri libegl1 libgles2 \
        xfce4 xfce4-terminal xfce4-xkb-plugin xfce4-pulseaudio-plugin xfce4-notifyd xfce4-taskmanager \
        lightdm lightdm-gtk-greeter pulseaudio pavucontrol network-manager-gnome dbus-x11 \
        policykit-1 xdg-utils fonts-dejavu-core \
        "/tmp/rombica-debs/rombica-a2-desktop_${V}_arm64.deb" >/dev/null
    cp "$THORIUM_DEB" "$R/tmp/thorium.deb"
    CH apt-get install -y -q /tmp/thorium.deb >/dev/null
    rm -f "$R/tmp/thorium.deb"
    # Thorium's "▶ HW" bookmark and h264ify policies come with the desktop package
    install -m 644 "$HERE/files/thorium-browser.helper.desktop" \
        "$R/usr/share/xfce4/helpers/thorium-browser.desktop"
    if [ -f "${YTDLP:-}" ]; then install -m 755 "$YTDLP" "$R/usr/local/bin/yt-dlp"
    else curl -sfL -o "$R/usr/local/bin/yt-dlp" https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp
         chmod 755 "$R/usr/local/bin/yt-dlp"; fi
    # keyboard us/ru (Alt+Shift), the panel / wallpaper / workspace setup for new users
    install -m 644 "$HERE/files/keyboard" "$R/etc/default/keyboard"
    cp -a "$HERE/files/skel/." "$R/etc/skel/"
    # Armbian's first-login wizard creates the user, sets LightDM autologin (user-session=xfce) and
    # starts LightDM itself; until then the console shows the wizard. Keep the autologin afterwards.
    rm -f "$R/etc/systemd/system/display-manager.service"
    touch "$R/root/.desktop_autologin"
fi

# the console font and keymap cache, as Debian keeps it after a change of the settings: ophub's image
# has an outdated one, so the first boot regenerated it in /tmp while Armbian was mounting zram there
# (console-setup.service failed)
CH setupcon --save-only
[ "$R/etc/console-setup/cached_setup_terminal.sh" -nt "$R/etc/default/console-setup" ] &&
    [ "$R/etc/console-setup/cached_setup_terminal.sh" -nt "$R/etc/default/keyboard" ] ||
    { echo "console-setup cache not updated"; exit 1; }
rm -rf "$R/tmp/rombica-debs"
CH depmod -a "$KVER"
CH apt-get clean
rm -f "$R/etc/resolv.conf"; mv "$R/etc/resolv.conf.build" "$R/etc/resolv.conf"
rm -rf "$R/var/lib/apt/lists/"*_dists_* "$R/root/.bash_history"
echo "rombica-a2 $VARIANT v$(cat "$HERE/../VERSION"), built $(date -u +%F) from $(basename "$BASE")" > "$R/etc/rombica-a2-image"
sync
echo "== root filesystem: $(df -h --output=used,avail "$R" | tail -1)"
echo "built $OUT ($VARIANT, S905L2)"

if [ -n "${OUT_S905X:-}" ]; then          # the same system with the S905X DTB selected
    cp --sparse=always "$OUT" "$OUT_S905X"
    L2=$(losetup -fP --show "$OUT_S905X"); M=$(mktemp -d)
    mount "${L2}p1" "$M"
    # the boot files came with the copy (rombica-boot-install ran in the chroot): only select the DTB
    [ -f "$M/dtb/amlogic/meson-gxl-s905x-rombica-a1.dtb" ]
    sed -i "s|^FDT=.*|FDT=/dtb/amlogic/meson-gxl-s905x-rombica-a1.dtb|" "$M/uEnv.txt"
    printf '# Rombica A1: meson-gxl-s905x-rombica-a1.dtb (selected below)\n# Rombica A2 VPM0822 with AP6181: meson-gxl-s905x-rombica-a2-ap6181.dtb\n' > "$M/rombica-dtb.txt"
    umount "$M"; rmdir "$M"; losetup -d "$L2"
    echo "built $OUT_S905X ($VARIANT, S905X)"
fi

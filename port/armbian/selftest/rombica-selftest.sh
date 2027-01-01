#!/bin/sh
# Developer test of an Armbian card without network or keyboard (never part of a released image):
# started once by rombica-selftest.service, writes /boot/selftest.txt (the FAT partition, which
# Android reads) and reboots. No network names or hardware addresses go into the report.
sleep 60                                  # let the first boot settle (resize, firstrun services)
exec > /boot/selftest.txt 2>&1
sec() { echo; echo "== $*"; sync; }
sec image;    cat /etc/rombica-a2-image; uname -r; tr -d '\0' < /proc/device-tree/model; echo; uptime
sec packages; dpkg-query -W -f '${Package} ${Version} ${Status}\n' 'rombica*'
sec failed;   systemctl --failed --no-legend
              for u in $(systemctl --failed --no-legend --plain | awk '{print $1}'); do
                  echo "-- $u"; journalctl -b -u "$u" --no-pager -o cat | tail -n 15; done
sec errors;   dmesg -l err,crit,alert,emerg | tail -n 40
sec mmc;      dmesg | grep -iE 'mmc[0-9]|meson-gx' | head -n 40
              grep . /sys/kernel/debug/mmc*/ios
sec wifi;     ls /sys/class/net; lsmod | grep -E 'brcm|cfg80211|ssv|rtw|8723'
              ip link set wlan0 up; sleep 5
              echo "networks seen: $(iw dev wlan0 scan 2>/dev/null | grep -c '^BSS ')"
sec usb;      dmesg | grep -iE 'dwc2|dwc3|usb-glue|usb [0-9]' | head -n 25
              echo "udc: $(ls /sys/class/udc 2>/dev/null)"; grep . /sys/class/usb_role/*/role
sec audio;    aplay -l; alsactl --no-ucm restore 2>&1 | head -n 5
              # the clock of the audio output: 10 s of silence must take 10 s (a wrong MPLL makes it ~11.9 s)
              for d in 0 1; do head -c $((48000 * 4 * 10)) /dev/zero > /tmp/silence.raw
                  t=$(date +%s.%N); aplay -q -D plughw:0,$d -f S16_LE -r 48000 -c 2 /tmp/silence.raw 2>&1 | head -n 3
                  awk -v d=$d -v a=$t -v b=$(date +%s.%N) 'BEGIN{printf "device %s: 10 s of samples played in %.2f s\n", d, b - a}'; done
sec leds;     for l in /sys/class/leds/*; do echo "$l: $(grep -o '\[[^]]*\]' $l/trigger) $(cat $l/brightness)"; done
sec remote;   ls /sys/class/rc; ir-keytable 2>&1 | sed -n 1,25p
sec video;    ls /dev/video* /dev/dri; lsmod | grep -E 'meson_vdec|lima'
sec display;  for c in /sys/class/drm/card*-HDMI*; do echo "$c $(cat $c/status) $(head -n 1 $c/modes)"; done
sec system;   cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_frequencies
              echo "temp $(cat /sys/class/thermal/thermal_zone0/temp)"; free -m; df -h / /boot; swapon --show
sec apt;      cat /etc/apt/sources.list.d/rombica.list
sec services; systemctl is-active NetworkManager rc-mouse rombica-swapfile usb-gadget lightdm
sec card;     # write 256 MB of random data, read it back from the card (not from the cache)
              dd if=/dev/urandom of=/var/tmp/cardtest bs=1M count=256 conv=fsync 2>&1 | tail -n 1
              a=$(sha1sum < /var/tmp/cardtest); echo 3 > /proc/sys/vm/drop_caches
              dd if=/var/tmp/cardtest of=/dev/null bs=1M 2>&1 | tail -n 1
              b=$(sha1sum < /var/tmp/cardtest); [ "$a" = "$b" ] && echo "readback ok" || echo "READBACK DIFFERS"
              rm /var/tmp/cardtest
sec errors-after; dmesg -l err,crit,alert,emerg | tail -n 15
sec done
sync
systemctl reboot

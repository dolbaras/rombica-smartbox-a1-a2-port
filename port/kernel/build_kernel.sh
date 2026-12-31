#!/bin/bash
# Build the Rombica A2 kernel and its vendor modules from source:
#   kernel         khadas/linux khadas-vims-pie (Amlogic Android P 4.9.113) + port/kernel/patches
#   media_modules  khadas/android_hardware_amlogic_media_modules khadas-vims-pie
#   mali           khadas/android_hardware_arm_gpu khadas-vim3-pie, utgard r8p0 (userspace r8p0)
#   dhd            khadas/android_hardware_wifi_broadcom_drivers_ap6xxx khadas-vims-pie (AP6181)
#   other Wi-Fi    the drivers of other boxes' chips (SSV, Realtek, MediaTek, ATBM), list below
# SlimBOX's Wi-Fi HAL detects the chip by its SDIO/USB id and loads the matching module; other boxes
# of this family come with different chips, the Rombica A2 has an AP6181 (dhd).
# All sources are pinned to the commits this port was tested with.
# Toolchain: Linaro GCC 6.3.1-2017.02 arm-linux-gnueabihf (the one SlimBOX's kernel was built with).
# The kbuild tree cannot live under a path with spaces, so everything is built in $KB.
#
# usage: build_kernel.sh <slimbox boot.img (template)> <out_dir>
#   out_dir/boot.img, out_dir/modules/*.ko, out_dir/firmware/video/*
# env: KB (default ~/build/rombica-smartbox-a2/kernel), JOBS, CMDLINE_APPEND (extra kernel args, testing only)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE="$(realpath "$1")"; OUT="$(realpath -m "$2")"
KB="${KB:-$HOME/build/rombica-smartbox-a2/kernel}"; JOBS="${JOBS:-$(nproc)}"
TC=gcc-linaro-6.3.1-2017.02-x86_64_arm-linux-gnueabihf
export PATH="$KB/$TC/bin:$PATH"
export KBUILD_BUILD_USER=dolbaras KBUILD_BUILD_HOST=rombica-a2
M="make ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- -j$JOBS"
mkdir -p "$KB"; cd "$KB"

fetch() {  # fetch <dir> <khadas repo> <commit>
    [ -d "$1" ] && return
    git init -q "$1"
    git -C "$1" fetch -q --depth 1 "https://github.com/khadas/$2.git" "$3"
    git -C "$1" checkout -q FETCH_HEAD
}
LINUX_BASE=d71236547be9b86d527de0f62c2092ec032fd0fa
fetch linux linux $LINUX_BASE
fetch media_modules android_hardware_amlogic_media_modules 09d4d27072363931e4424f411ec4087a74d3c009
fetch gpu android_hardware_arm_gpu be29f1f274e3798d3ab2d7c489e47f8de20e8cf3
fetch wifi_ap6xxx android_hardware_wifi_broadcom_drivers_ap6xxx 2218a835e2604198ceb9d1c5dbd9f8ef0f92f72c
# other Wi-Fi drivers: <directory> <khadas repo android_hardware_wifi_...> <commit>
# (khadas-vims-pie; khadas-vim3-pie or -p-64bit where there is no such branch)
WIFI_REPOS="
ssv      icomm_drivers_ssv6xxx      0dddfae91c07bd11274c443b6480a0a88234deed
8188eu   realtek_drivers_8188eu     75b6ac0401fbc803e2b4634f286ffc9179f6df97
8188fu   realtek_drivers_8188ftv    4e25b5eae05b2db736273dc36c9ce1979e001888
8189es   realtek_drivers_8189es     9044b3b78b0d7b5532a2e7bf108bce345d81dec8
8189fs   realtek_drivers_8189ftv    11cdc07dd29ab4055ec76974e246708ae8457605
8723bs   realtek_drivers_8723bs     143ba772cbe9119220e29ccfac540010197eb56e
8723bu   realtek_drivers_8723bu     65b0ac27c8cb26ace641d70deb7e8e3a37fe1b73
8723ds   realtek_drivers_8723ds     770e48a43b883b0bcd59a99b81f02e368b1bb5bb
8723du   realtek_drivers_8723du     77b64556dc40b9861d68992bed29042cf1cfa1a4
8821cs   realtek_drivers_8821cs     ad98e26024159650b6526567f8efb114740edd2f
8821cu   realtek_drivers_8821cu     a28da3f066127b4e2ccc3450dcc88d3f1b2f50d2
8822bs   realtek_drivers_8822bs     1f00111a1e31cd490691bc4530da3e5a4fac723a
8822bu   realtek_drivers_8822bu     b077c6d1cd38a9138a90c1cae005fcb27d4ed67f
8822cs   realtek_drivers_8822cs     4e31d08990bc2a84c937bf17d5be4b899ceb70ed
mt7601   mtk_drivers_mt7601         68b10c676c4bc3fa3e7debee855478773181ddc2
mt7668   mtk_drivers_mt7668         fd76e10404b220c552fc7951f5a359b56d599e3b
atbm     atbm                       8d5815f7cebf5f50508240df0f1005577bc61264
"
while read -r d repo commit; do
    [ -z "$d" ] || fetch "wifi_$d" "android_hardware_wifi_$repo" "$commit"
done <<<"$WIFI_REPOS"
if [ ! -d "$TC" ]; then   # releases.linaro.org is gone; Armbian mirrors the original tarball
    for m in https://dl.armbian.com/_toolchain \
             https://mirrors.tuna.tsinghua.edu.cn/armbian-releases/_toolchain; do
        curl -sfL --retry 3 -o $TC.tar.xz "$m/$TC.tar.xz" && break
    done
    echo "31d591c7bbd06ae31385bcdfd37ab702  $TC.tar.xz" | md5sum -c --quiet
    tar xJf $TC.tar.xz && rm $TC.tar.xz
fi

echo "== kernel patches"
patches=("$HERE"/patches/*.patch)
if [ "$(git -C linux rev-parse HEAD)" = $LINUX_BASE ]; then
    git -C linux -c user.name=build -c user.email=build@localhost am -q "${patches[@]}"
fi
# the tree must be the pinned base + exactly our patches (also true for a developer's tree)
want=$(cat "${patches[@]}" | git patch-id --stable | cut -d" " -f1)
have=$(git -C linux log -p --reverse $LINUX_BASE..HEAD | git patch-id --stable | cut -d" " -f1)
[ "$want" = "$have" ] || { echo "linux tree does not match port/kernel/patches"; exit 1; }

echo "== kernel"
# reproducible: build number 1, build time = date of the newest patch
export KBUILD_BUILD_VERSION=1
KBUILD_BUILD_TIMESTAMP="$(sed -n 's/^Date: //p' "${patches[-1]}")"; export KBUILD_BUILD_TIMESTAMP
export SOURCE_DATE_EPOCH="$(date -d "$KBUILD_BUILD_TIMESTAMP" +%s)"   # uImage header (mkboot.py)
mkdir -p out_k
cp "$HERE/rombica_a2.config" out_k/.config
rm -f out_k/include/generated/compile.h   # mkcompile_h keeps an old one if only the date differs
$M -C linux O=../out_k olddefconfig >/dev/null
$M -C linux O=../out_k zImage modules >build_kernel.log 2>&1 || { tail -30 build_kernel.log; exit 1; }

echo "== media modules"
rm -rf mm_build && cp -a media_modules/drivers mm_build
CONFIGS=$(sed -n '/^CONFIGS :=/,/^$/p' media_modules/Media.mk | grep -o 'CONFIG_[A-Z0-9_]*=m')
$M -C out_k M="$KB/mm_build" $CONFIGS EXTRA_CFLAGS+="-I$KB/mm_build/include" modules \
    >build_media.log 2>&1 || { tail -30 build_media.log; exit 1; }

echo "== mali (utgard r8p0)"
rm -rf mali_build && mkdir mali_build && cp -a gpu/utgard/r8p0/* gpu/utgard/platform mali_build/
sed -i 's/BUILD_DATE=$(shell date)/BUILD_DATE=$(KBUILD_BUILD_TIMESTAMP)/' mali_build/Kbuild  # reproducible
$M -C out_k M="$KB/mali_build" CONFIG_MALI400=m CONFIG_MALI450=m \
    EXTRA_CFLAGS="-DCONFIG_MALI400=m -DCONFIG_MALI450=m" CONFIG_AM_VDEC_H264_4K2K=y modules \
    >build_mali.log 2>&1 || { tail -30 build_mali.log; exit 1; }

echo "== dhd (AP6181)"
rm -rf dhd_build && cp -a wifi_ap6xxx/bcmdhd.100.10.315.x dhd_build
$M -C out_k M="$KB/dhd_build" CONFIG_BCMDHD_SDIO=y modules \
    >build_dhd.log 2>&1 || { tail -30 build_dhd.log; exit 1; }

# build_wifi <name> <source dir> [make arguments]: out of a fresh copy in <name>_build
build_wifi() {
    local name=$1 src=$2; shift 2
    echo "== $name"
    rm -rf "${name}_build" && cp -a "$src" "${name}_build"
    # reproducible: several drivers embed their build date
    { grep -rlE '__DATE__|__TIME__' "${name}_build" --include='*.[ch]' || true; } |
        xargs -r sed -i 's/__DATE__/"-"/g; s/__TIME__/"-"/g'
    $M -C out_k M="$KB/${name}_build" "$@" modules >"build_$name.log" 2>&1 ||
        { tail -30 "build_$name.log"; exit 1; }
}
build_wifi ssv6051 wifi_ssv/ssv6051 KBUILD_TOP="$KB/ssv6051_build" CONFIG_SSV6200_CORE=m
build_wifi ssv6x5x wifi_ssv/ssv6x5x KBUILD_TOP="$KB/ssv6x5x_build"
for r in 8188eu:rtl8xxx_EU 8188fu:rtl8188FU 8189es:rtl8189ES 8189fs:rtl8189FS 8723bs:rtl8723BS \
         8723bu:rtl8723BU 8723ds:rtl8723DS 8723du:rtl8723DU 8821cs:rtl8821CS 8821cu:rtl8821CU 8822bs:rtl8822BS \
         8822bu:rtl8822BU 8822cs:rtl88x2CS; do
    build_wifi "${r%:*}" "wifi_${r%:*}/${r#*:}"
done
build_wifi mt7601 wifi_mt7601
build_wifi mt7668 wifi_mt7668/drv_wlan/MT6632/wlan CONFIG_MTK_COMBO_WIFI_HIF=sdio MTK_COMBO_CHIP=MT7668
build_wifi atbm wifi_atbm/atbm602x CONFIG_ATBM_APOLLO=m CONFIG_ATBM_APOLLO_USB=y CONFIG_ATBM602X=m \
    CONFIG_ATBM_WIRELESS=m

echo "== collect"
# The modules SlimBOX loads (vendor init.amlogic.*.rc), except amvdec_vp9: the S905L2 has no VP9
# hardware (Amlogic's vvp9.c has the GXLX exclusion commented out) and tb_detect (closed source).
rm -rf "$OUT"; mkdir -p "$OUT/modules" "$OUT/firmware/video"
cp mali_build/mali.ko dhd_build/dhd.ko "$OUT/modules/"
# the names SlimBOX's Wi-Fi HAL loads; each must be built
for m in ssv6051 ssv6x5x 8188eu 8188fu 8189es 8189fs 8723bs 8723bu 8723ds 8723du 8821cs 8821cu \
         8822bs 8822bu 8822cs mt7601usta mtprealloc wlan_mt76x8_sdio atbm602x_usb; do
    ko=$(find ./*_build -name "$m.ko" -print -quit)
    cp "${ko:?$m.ko was not built}" "$OUT/modules/"
done
for m in media_clock firmware decoder_common stream_input amvdec_avs amvdec_h264 amvdec_mh264 \
         amvdec_h264mvc amvdec_h265 amvdec_mjpeg amvdec_mmjpeg amvdec_mpeg12 amvdec_mmpeg12 \
         amvdec_mpeg4 amvdec_mmpeg4 amvdec_real amvdec_vc1 amvdec_avs2 encoder vpu; do
    cp "$(find mm_build -name "$m.ko")" "$OUT/modules/"
done
arm-linux-gnueabihf-strip --strip-debug "$OUT"/modules/*.ko
cp media_modules/firmware/* "$OUT/firmware/video/"
echo "$SOURCE_DATE_EPOCH" > "$OUT/SOURCE_DATE_EPOCH"          # build.sh packs recovery with it
python3 "$HERE/mkboot.py" "$TEMPLATE" out_k/arch/arm/boot/zImage "$OUT/boot.img" \
    ${CMDLINE_APPEND:+--cmdline-append "$CMDLINE_APPEND"}
echo "built: $OUT"

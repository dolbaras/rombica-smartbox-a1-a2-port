#!/bin/bash
# Build the kernel image of the Rombica Armbian images: ophub's kernel 6.18.51 (same source, config
# and toolchain family, same release string, so ophub's own modules load) with the port's driver
# patches from kernel/. The image replaces /boot/zImage; the modules stay ophub's.
#   0001  meson-gx-mmc: microSD high speed on S905L2 (GXLX) needs another clock core phase
# Also builds the port's modules (build_modules.sh, which prepares toolchain, source and config).
#
# usage: build_kernel.sh [out_dir]   (default: $KB/kernel-out)
# env:   KB  work directory (default ~/build/rombica-smartbox-a2/armbian)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
KVER=6.18.51-ophub
KB="${KB:-$HOME/build/rombica-smartbox-a2/armbian}"
OUT="$(realpath -m "${1:-$KB/kernel-out}")"
TC="$KB/toolchain/arm-gnu-toolchain-15.2.rel1-x86_64-aarch64-none-linux-gnu/bin/aarch64-none-linux-gnu-"
K="$KB/linux-6.18.51"

KB="$KB" "$HERE/build_modules.sh" "$OUT/modules"    # not over the ones in the repository

# no Rust (ophub builds without it); a neutral builder name, not the one of this computer
M=(ARCH=arm64 CROSS_COMPILE="$TC" LOCALVERSION= RUSTC=false
   KBUILD_BUILD_USER=dolbaras KBUILD_BUILD_HOST=localhost -j"$(nproc)")
cd "$K"                                   # make passes $PWD to tools that break on a space
trap 'git -C "$K" checkout -q -- drivers/mmc' EXIT
git -C "$K" apply "$HERE"/kernel/*.patch
make -C "$K" "${M[@]}" olddefconfig >/dev/null
make -C "$K" "${M[@]}" Image
[ "$(make -s -C "$K" "${M[@]}" kernelrelease)" = "$KVER" ]
grep -q ' meson_gxlx_data$' "$K/System.map"

mkdir -p "$OUT"
cp "$K/arch/arm64/boot/Image" "$OUT/zImage"
cp "$K/System.map" "$OUT/System.map"
ls -l "$OUT"

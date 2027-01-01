#!/bin/bash
# Make the port's apt repository (flat, signed) from the packages of build_deb.sh: the content of
# the "apt" branch of the ROMs repository, from which installed Armbian systems update
# (apt update && apt upgrade). Publishing is a separate step (commit and push of <repo_dir>).
# usage: publish_apt.sh <dir with the .deb files> <repo_dir>
# The signing key is the developer's (port/keys/apt-gnupg, never published).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
IN="$(realpath "$1")"; R="$(realpath -m "$2")"; mkdir -p "$R"
export GNUPGHOME="$HERE/../keys/apt-gnupg"
[ -d "$GNUPGHOME" ] || { echo "no signing key in $GNUPGHOME"; exit 1; }
cp "$IN"/rombica-a2-*.deb "$R/"
cd "$R"
apt-ftparchive packages . > Packages
gzip -9nc Packages > Packages.gz
rm -f Release InRelease Release.gpg
apt-ftparchive -o APT::FTPArchive::Release::Origin=Dolbaras \
    -o APT::FTPArchive::Release::Label="Rombica SmartBox A1/A2" release . > ../Release.tmp
mv ../Release.tmp Release
gpg --batch --yes --clearsign -o InRelease Release
gpg --batch --yes --armor --detach-sign -o Release.gpg Release
ls -l "$R"

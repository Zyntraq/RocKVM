#!/usr/bin/env bash
set -euo pipefail

project=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
work=${ROCKVM_IMAGE_WORK:-$project/.image-work}
name=Armbian_26.11.3_Renegade_trixie_current_6.18.65_minimal.img.xz
url=https://mirror.vinehost.net/armbian/dl/renegade/archive/$name
signer=DF00FAF1C577104B50BF1D0093D6889F9F0E78D5
checksum=56e05fdeec346eb56c3952d5b3917399993a81fa334df9649abce41b23e57950
mkdir -p "$work"
cd "$work"
keyhome=$(mktemp -d)
trap 'rm -rf -- "$keyhome"' EXIT
if [[ ! -f armbian-renegade.img.xz ]]; then
    curl -fsSL --retry 3 "$url" -o armbian-renegade.img.xz.new
    mv armbian-renegade.img.xz.new armbian-renegade.img.xz
fi
printf '%s  armbian-renegade.img.xz\n' "$checksum" | sha256sum -c
curl -fsSL --retry 3 "$url.asc" -o armbian-renegade.asc
curl -fsSL --retry 3 "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$signer" -o armbian-image.key
gpg --homedir "$keyhome" --batch --import armbian-image.key
gpg --homedir "$keyhome" --batch --status-fd 1 --verify armbian-renegade.asc armbian-renegade.img.xz |
    grep -F "VALIDSIG $signer" >/dev/null
xz -dc armbian-renegade.img.xz >base.img.new
mv base.img.new base.img

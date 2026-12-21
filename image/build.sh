#!/usr/bin/env bash
set -euo pipefail

[[ $EUID == 0 && $# == 1 ]] || { echo 'Usage: sudo unshare -m image/build.sh /path/to/qemu-aarch64-static' >&2; exit 1; }
project=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
work=${ROCKVM_IMAGE_WORK:-$project/.image-work}
out=$project/dist/release
base=$work/base.img
qemu=$(realpath "$1")
test -s "$base"
test -x "$qemu"
command -v zerofree >/dev/null
build=$(mktemp -d "$work/build.XXXXXXXX")
image=$build/rockvm.img
binfmt=/proc/sys/fs/binfmt_misc
rule=$binfmt/rockvm-aarch64
root=$(mktemp -d)
loop=
registered=false
staged=false
complete=false

cleanup() {
    if mountpoint -q "$root/dev/pts"; then umount "$root/dev/pts"; fi
    if mountpoint -q "$root/dev"; then umount "$root/dev"; fi
    if mountpoint -q "$root/proc"; then umount "$root/proc"; fi
    if mountpoint -q "$root"; then
        if $staged; then
            if [[ -e $root/etc/.rockvm-policy || -L $root/etc/.rockvm-policy ]]; then
                mv -f "$root/etc/.rockvm-policy" "$root/usr/sbin/policy-rc.d"
            else
                rm -f "$root/usr/sbin/policy-rc.d"
            fi
        fi
        if [[ -L $root/etc/.rockvm-resolv || -f $root/etc/.rockvm-resolv ]]; then
            mv -f "$root/etc/.rockvm-resolv" "$root/etc/resolv.conf"
        fi
        rm -rf -- "$root/tmp/rockvm-stage"
        umount "$root"
    fi
    if [[ -n $loop ]]; then losetup -d "$loop"; loop=; fi
    if $registered; then printf '%s\n' -1 >"$rule"; registered=false; fi
}
finish() {
    cleanup
    rmdir -- "$root"
    if $complete; then
        rm -f -- "$image"
        rmdir -- "$build"
    else
        printf 'Unpublished build files kept for diagnosis at %s\n' "$build" >&2
    fi
}
trap finish EXIT

cp --sparse=always "$base" "$image"
truncate -s 4G "$image"
parted -s "$image" resizepart 1 100%
loop=$(losetup --find --show --partscan "$image")
part=${loop}p1
fs_status=0
e2fsck -pf "$part" || fs_status=$?
(( fs_status <= 1 ))
resize2fs "$part"
mount -o noatime "$part" "$root"
grep -Fxq BOARD=renegade "$root/etc/armbian-release"
test -f "$root/boot/dtb/rockchip/rk3328-roc-cc.dtb"

if ! [[ -e $binfmt/qemu-aarch64 ]]; then
    [[ ! -e $rule ]]
    printf '%s' ":rockvm-aarch64:M::\\x7fELF\\x02\\x01\\x01\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x02\\x00\\xb7\\x00:\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\x00\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xfe\\xff\\xff\\xff:$qemu:F" >"$binfmt/register"
    registered=true
fi

mount -t proc proc "$root/proc"
mount -t tmpfs -o mode=755 tmpfs "$root/dev"
mknod -m 666 "$root/dev/null" c 1 3
mknod -m 666 "$root/dev/zero" c 1 5
mknod -m 666 "$root/dev/random" c 1 8
mknod -m 666 "$root/dev/urandom" c 1 9
mkdir "$root/dev/pts" "$root/dev/shm"
chmod 1777 "$root/dev/shm"
mount -t devpts -o newinstance,ptmxmode=0666,mode=0620 devpts "$root/dev/pts"
ln -s pts/ptmx "$root/dev/ptmx"
ln -s /proc/self/fd "$root/dev/fd"

mv "$root/etc/resolv.conf" "$root/etc/.rockvm-resolv"
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
if [[ -e $root/usr/sbin/policy-rc.d || -L $root/usr/sbin/policy-rc.d ]]; then
    mv "$root/usr/sbin/policy-rc.d" "$root/etc/.rockvm-policy"
fi
staged=true
printf '#!/bin/sh\nexit 101\n' >"$root/usr/sbin/policy-rc.d"
chmod 755 "$root/usr/sbin/policy-rc.d"
test "$(chroot "$root" uname -m)" = aarch64
test "$(chroot "$root" dpkg --print-architecture)" = arm64

install -d "$root/tmp/rockvm-stage" "$root/usr/local/share/rockvm/image"
cp -a "$project/install.sh" "$project/board" "$project/image/provision.sh" "$root/tmp/rockvm-stage/"
install -m644 "$project/README.md" "$root/usr/local/share/rockvm/README.md"
install -m644 "$project/image/FIRST-BOOT.md" "$root/usr/local/share/rockvm/image/FIRST-BOOT.md"
unshare --uts bash -c 'hostname rockvm-build; exec chroot "$1" /bin/bash /tmp/rockvm-stage/provision.sh' _ "$root"
cmp "$project/board/nginx.conf" "$root/etc/kvmd/nginx/rockvm.conf"
cmp "$project/board/rockvm-setup" "$root/usr/local/sbin/rockvm-setup"
cmp "$project/README.md" "$root/usr/local/share/rockvm/README.md"
cmp "$project/image/FIRST-BOOT.md" "$root/usr/local/share/rockvm/image/FIRST-BOOT.md"
python3 "$project/image/audit.py" filesystem "$root"

cleanup
sfdisk --verify "$image"
# The DOS partition table changes when the root partition grows. Compare the
# entire gap after the MBR to check the Rockchip bootloader was preserved.
cmp -i 512:512 -n $((32768 * 512 - 512)) "$base" "$image"
loop=$(losetup --find --show --partscan "$image")
zerofree "${loop}p1"
e2fsck -fn "${loop}p1"
losetup -d "$loop"
loop=
python3 "$project/image/audit.py" raw "$image"
name=RocKVM-Renegade-Armbian-26.11.3-trixie-arm64.img.xz
xz -T4 -4 -c "$image" >"$build/$name"
xz -t "$build/$name"
(
    cd "$build"
    sha256sum "$name" >"$name.sha256"
)
mkdir -p "$out"
mv "$build/$name" "$build/$name.sha256" "$out/"
complete=true
printf 'Flashable image: %s\n' "$out/$name"

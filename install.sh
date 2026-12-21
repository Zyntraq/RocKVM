#!/usr/bin/env bash
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

board_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/board" && pwd)
prefix=/opt/rockvm
kvmd_bin=$prefix/venv/bin
config=/etc/kvmd

[[ $# == 1 ]] || fail "Usage: bash install.sh /dev/v4l/by-id/DEVICE-video-index0"
capture=$1
root_command=(sudo)
if [[ $capture == --image-build ]]; then
    [[ $EUID == 0 ]] || fail "Image staging must run as root inside the image."
    root_command=()
else
    [[ $EUID != 0 ]] || fail "Run as your regular Armbian user with sudo access."
    [[ $capture =~ ^/dev/v4l/by-(id|path)/[a-zA-Z0-9._:+-]+-video-index0$ && -c $capture ]] ||
        fail "Choose an existing /dev/v4l/by-id or /dev/v4l/by-path video-index0 device."
fi
as_root() { "${root_command[@]}" "$@"; }
[[ $(uname -m) == aarch64 ]] || fail "Expected an arm64 operating system."
[[ -e /etc/armbian-release && -r /etc/os-release ]] || fail "Expected Armbian."
source /etc/os-release
[[ $ID == debian && ${VERSION_CODENAME:-} == trixie ]] ||
    fail "Use Armbian Minimal based on Debian 13 (Trixie)."
if [[ $capture != --image-build ]]; then
    tr '\0' '\n' </proc/device-tree/compatible | grep -Fxq firefly,roc-rk3328-cc ||
        fail "Expected a Renegade ROC-RK3328-CC device tree."
    [[ -e /sys/class/udc/ff580000.usb ]] ||
        fail "The USB device controller is missing. Apply the overlay in README.md and reboot."
fi

if [[ ! -f $prefix/.rockvm && ( -e $config || -e $prefix || -e /usr/lib/kvmd/main.yaml ) ]]; then
    fail "An existing KVMD installation or /opt/rockvm directory needs to be migrated first."
fi
if [[ $capture != --image-build ]] &&
    { systemctl is-active --quiet rockvm.service || systemctl is-active --quiet rockvm-web.service; }; then
    fail "Stop rockvm-web.service, rockvm.service and rockvm-otg.service before reinstalling."
fi

as_root apt-get update
as_root apt-get install -y --no-install-recommends \
    git ca-certificates build-essential pkg-config libjpeg-dev libevent-dev libbsd-dev \
    nginx v4l-utils gpiod libxkbcommon0 \
    python3-venv python3-dev python3-wheel python3-setuptools \
    python3-aiofiles python3-aiohttp python3-async-lru python3-bcrypt python3-dbus-next \
    python3-evdev python3-libgpiod python3-netifaces python3-passlib python3-pil \
    python3-psutil python3-pygments python3-pyotp python3-qrcode python3-ruamel.yaml \
    python3-serial python3-setproctitle python3-systemd python3-xlib python3-yaml python3-zstandard

build_dir=$(mktemp -d)
trap 'rm -rf -- "$build_dir"' EXIT
fetch_release() {
    local repo=$1 tag=$2 commit=$3
    git clone --depth 1 --branch "$tag" "https://github.com/pikvm/$repo.git" "$build_dir/$repo"
    [[ $(git -C "$build_dir/$repo" rev-parse HEAD) == "$commit" ]] ||
        fail "Unexpected commit for $repo $tag."
}
fetch_release kvmd v4.199 2e2dd500c57c02ccfa6c9508e432cedee26b8892
fetch_release ustreamer v6.47 12cf4492bd6889ff074ca1178713fa1a380a6f1d
kvmd_src=$build_dir/kvmd
streamer_src=$build_dir/ustreamer
git -C "$kvmd_src" apply "$board_dir/kvmd-renegade.patch"

make -C "$streamer_src" -j2
python3 -m venv --system-site-packages "$build_dir/build-venv"
"$build_dir/build-venv/bin/pip" wheel --no-build-isolation --no-deps \
    --wheel-dir "$build_dir/wheels" "$kvmd_src" "$streamer_src/python"

getent group kvmd >/dev/null || as_root groupadd --system kvmd
id kvmd >/dev/null 2>&1 || as_root useradd --system --gid kvmd --home-dir /nonexistent --shell /usr/sbin/nologin kvmd
as_root install -d "$prefix/bin" "$config/override.d" "$config/nginx" \
    /usr/share/kvmd /usr/lib/kvmd /usr/local/lib/rockvm
as_root touch "$prefix/.rockvm"
as_root python3 -m venv --system-site-packages "$prefix/venv"
as_root "$kvmd_bin/pip" install --no-index --no-deps --force-reinstall "$build_dir/wheels/"*.whl
as_root install -Dm755 "$streamer_src/src/ustreamer.bin" "$prefix/bin/ustreamer"

as_root cp -a "$kvmd_src/web" "$kvmd_src/contrib/keymaps" /usr/share/kvmd/
as_root install -d /usr/share/kvmd/extras
as_root install -m644 "$kvmd_src/configs/nginx/"*.conf "$config/nginx/"
as_root install -m644 "$board_dir/nginx.conf" "$config/nginx/rockvm.conf"
as_root install -m644 "$board_dir/main.yaml" /usr/lib/kvmd/main.yaml
as_root install -m644 "$board_dir/renegade-device-setup.py" /usr/local/lib/rockvm/
as_root install -m755 "$board_dir/rockvm-setup" /usr/local/sbin/rockvm-setup
printf '%s\n' 'PIKVM_MODEL=RocKVM' 'PIKVM_VIDEO=UVC' 'PIKVM_BOARD=ROC-RK3328-CC' |
    as_root tee /usr/lib/kvmd/platform >/dev/null
as_root install -m644 "$board_dir/renegade-hid.rules" /etc/udev/rules.d/99-rockvm-hid.rules

for file in override.yaml meta.yaml web.css totp.secret; do
    if [[ ! -e $config/$file ]]; then
        as_root install -m644 "$kvmd_src/configs/kvmd/$file" "$config/$file"
    fi
done
if [[ ! -e $config/htpasswd ]]; then
    as_root install -m640 -g kvmd /dev/null "$config/htpasswd"
fi

as_root install -m644 "$board_dir/rockvm.conf" /etc/tmpfiles.d/
as_root install -m644 "$board_dir/rockvm-modules.conf" /etc/modules-load.d/rockvm.conf
as_root install -m644 "$board_dir/"rockvm*.service /etc/systemd/system/
as_root runuser -u kvmd -- "$kvmd_bin/kvmd" --dump-config >/dev/null
if [[ $capture != --image-build ]]; then
    as_root systemd-tmpfiles --create /etc/tmpfiles.d/rockvm.conf
    as_root systemctl daemon-reload
    as_root /usr/local/sbin/rockvm-setup "$capture"
fi

#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

cd /tmp/rockvm-stage
if [[ ${ROCKVM_RESUME_SOFTWARE:-0} == 1 ]]; then
    test -x /usr/local/sbin/rockvm-setup
    test -f /etc/systemd/system/rockvm-web.service
    /opt/rockvm/venv/bin/kvmd --dump-config >/dev/null
    install -m644 board/nginx.conf /etc/kvmd/nginx/rockvm.conf
    install -m644 board/rockvm-web.service /etc/systemd/system/rockvm-web.service
    install -m755 board/rockvm-setup /usr/local/sbin/rockvm-setup
else
    bash install.sh --image-build
fi
if ! command -v dtc >/dev/null || ! command -v curl >/dev/null; then
    apt-get install -y --no-install-recommends device-tree-compiler curl
fi

armbian-add-overlay board/rockvm-usb-peripheral.dts
dtb=$(find -L /boot/dtb -name rk3328-roc-cc.dtb -print -quit)
test -n "$dtb"
fdtoverlay -i "$dtb" -o /tmp/rockvm-check.dtb /boot/overlay-user/rockvm-usb-peripheral.dtbo
test "$(fdtget /tmp/rockvm-check.dtb /usb@ff580000 dr_mode)" = peripheral
test "$(fdtget /tmp/rockvm-check.dtb -t s "$(fdtget /tmp/rockvm-check.dtb /__symbols__ i2s1)" status)" = disabled
grep -Eq '^user_overlays=.*\brockvm-usb-peripheral\b' /boot/armbianEnv.txt

if ! command -v tailscale >/dev/null; then
    curl -fsSL --retry 3 https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg \
        -o /usr/share/keyrings/tailscale-archive-keyring.gpg
    curl -fsSL --retry 3 https://pkgs.tailscale.com/stable/debian/trixie.tailscale-keyring.list \
        -o /etc/apt/sources.list.d/tailscale.list
    apt-get update
    apt-get install -y --no-install-recommends tailscale
fi
systemctl --root=/ disable nginx.service
systemctl --root=/ enable tailscaled.service
rm -f /etc/ssh/ssh_host_{ecdsa,ed25519,rsa}_key{,.pub}
test -f /usr/lib/systemd/system/sshd-keygen.service
systemctl --root=/ add-wants ssh.service sshd-keygen.service
systemctl --root=/ add-wants ssh.socket sshd-keygen.service
# Debian creates keys before SSH starts. Skip Armbian's later rotation.
sed -i 's/^OPENSSHD_REGENERATE_HOST_KEYS=.*/OPENSSHD_REGENERATE_HOST_KEYS=false/' /etc/default/armbian-firstrun
grep -Fxq OPENSSHD_REGENERATE_HOST_KEYS=false /etc/default/armbian-firstrun
# A missing ID activates ConditionFirstBoot in Debian's sshd-keygen.service.
rm -f /etc/machine-id /var/lib/dbus/machine-id /var/lib/systemd/random-seed
ln -s /etc/machine-id /var/lib/dbus/machine-id

install -d /run/rockvm-web
nginx -t -c /etc/kvmd/nginx/rockvm.conf
rm -rf -- /run/rockvm-web
test ! -s /etc/kvmd/htpasswd
test -x /usr/local/sbin/rockvm-setup
/opt/rockvm/bin/ustreamer --version
/opt/rockvm/venv/bin/kvmd-otg --dump-config >/dev/null
tailscale version
apt-get clean

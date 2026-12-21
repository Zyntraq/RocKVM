# RocKVM for the Libre Computer Renegade

RocKVM brings the PiKVM console to the **Libre Computer ROC-RK3328-CC Renegade**. It builds two upstream PiKVM projects, KVMD 4.199 for the KVM service and web console, and uStreamer 6.47 for video streaming. [KVMD upstream repository](https://github.com/pikvm/kvmd) · [uStreamer upstream repository](https://github.com/pikvm/ustreamer)

RocKVM adds an Armbian installer and image build, a device-tree overlay for USB keyboard and mouse emulation, UVC MJPEG HDMI capture with a starting mode of 720p at 15 fps for the 1 GB model, and GPIO controls for the target PC’s Power and Reset switches. It also patches KVMD for Debian’s Python 3.13 and lets it run without Raspberry Pi health telemetry.

The installer targets **Armbian Minimal, Debian 13 (Trixie), arm64**. If the board currently boots LibreELEC, use a spare microSD card for Armbian so you can switch back. [Armbian Renegade images](https://armbian.com/boards/renegade)

For a prebuilt image, follow the [first-boot guide](image/FIRST-BOOT.md) to verify the download, flash a microSD card, and configure your capture device. Use the hardware wiring sections below for USB HID and the optional Power and Reset connections.

## 1. Enable USB device mode

Boot Armbian, connect Ethernet, and copy this project to the board. In the project directory, install and activate the overlay:

```sh
sudo apt update
sudo apt install device-tree-compiler
sudo armbian-add-overlay board/rockvm-usb-peripheral.dts
sudo reboot
```

After reboot, check that the USB device controller exists:

```sh
ls /sys/class/udc
tr -d '\000' </proc/device-tree/usb@ff580000/dr_mode; echo
```

Expect `ff580000.usb` and `peripheral`. The overlay also disables I2S1, which shares the selected GPIO pins. If the controller is absent, check `journalctl -kb` for `dwc2` messages and verify that the kernel has DWC2 peripheral or dual-role support plus ConfigFS HID. [Linux Renegade device tree](https://github.com/torvalds/linux/blob/master/arch/arm64/boot/dts/rockchip/rk3328-roc.dtsi)

## 2. Connect HDMI capture and install

Connect the **target PC's HDMI output** to the capture dongle. Plug the dongle into the Renegade's **blue USB 3.0 host port**. Identify the dongle by unplugging it and checking which entry disappears:

```sh
ls -l /dev/v4l/by-id/*video-index0 /dev/v4l/by-path/*video-index0 2>/dev/null
```

Run the installer with that exact path. Prefer `by-id` if available. If you use `by-path`, leave the dongle in the same port.

```sh
bash install.sh /dev/v4l/by-id/REPLACE-WITH-YOUR-CAPTURE-DEVICE-video-index0
```

The installer prompts you to set the PiKVM `admin` password, then starts the services. If the dongle advertises MJPEG but the default size gives a blank picture, list the capture modes and pick an advertised size in the PiKVM stream settings:

```sh
sudo v4l2-ctl -d /dev/kvmd-video --list-formats-ext
```

## 3. Connect keyboard and mouse

The USB 2.0 OTG connector is the lower port of the stacked USB 2.0 Type-A pair. Power the Renegade separately through its power input. Use a USB data cable or adapter made for this Type-A device connection with **the 5 V/VBUS path isolated** between the boards. Keep data and ground connected. Avoid a straight-through Type-A to Type-A cable, which can join the two 5 V rails. [Firefly Renegade port identification](https://community.t-firefly.com/en/docs/products/motherboard/ROC-RK3328-CC/flash-emmc) · [PiKVM USB back-power guidance](https://docs.pikvm.org/faq/)

## 4. Wire Power and Reset

Use two isolated, normally open dry-contact channels with inputs that accept an active-high 3.3 V logic signal. A relay module must provide its own coil driver and flyback protection. Keep both inputs off during boot and when the GPIO is released, using input pull-downs where the module needs them. Confirm your module's input specifications before connecting it. [Libre Computer Renegade header map](https://hub.libre.computer/t/gpio-pinout-header-maps-and-wiring-tool-for-libre-computer-boards/28)

| Function | Physical Renegade header pin | RK3328 line | Connect the isolated contacts across |
| --- | --- | --- | --- |
| Power | 11 | GPIO2_C4, bank offset 20 | PC motherboard PWR_SW pair |
| Reset | 13 | GPIO2_C5, bank offset 21 | PC motherboard RESET_SW pair |
| Input-side reference | 6 | GND | Module input-side ground, per its wiring diagram |

Disconnect the PC from AC while wiring the front-panel header. Connect relay COM and NO (or equivalent isolated switch outputs) across each motherboard switch pair. You can put the contacts in parallel with the existing case buttons. Keep motherboard switch wires on the isolated contact side. Avoid connecting a motherboard switch or relay coil directly to a Renegade GPIO.

In PiKVM, **PC buttons** offers **Power** and **Reset**, each with a confirmation and a 250 ms pulse. After opening the console in step 5, test each channel with a continuity meter while the relay contacts are disconnected from the PC. Check that they stay open through a Renegade reboot. Then connect the switch pairs and test Power and Reset individually. The profile uses only the two switch wires per button and has no target power-state readback.

## 5. Open the KVM console

After setup, open `http://<board-ip>/` in a browser on the same LAN. Replace `<board-ip>` with the address your router assigned to the Renegade. Sign in as `admin` with the password you set during setup. Use this HTTP endpoint on a trusted LAN.

### Optional access over Tailscale

Install Tailscale on the Renegade using its Debian instructions and enable MagicDNS and HTTPS certificates for your tailnet. Then run:

```sh
sudo tailscale up
sudo tailscale serve --bg http://127.0.0.1:8080
tailscale serve status
```

Open the reported HTTPS URL from a device on the tailnet and log in as `admin`. Tailscale Serve uses the web server's loopback listener and publishes it privately to your tailnet. Use your tailnet access policy to limit which users can connect. [Install Tailscale on Debian](https://tailscale.com/docs/install/linux) · [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve)

## Diagnostics and rollback

```sh
sudo systemctl status rockvm-otg rockvm rockvm-web
sudo journalctl -b -u rockvm-otg -u rockvm -u rockvm-web --no-pager
ls -l /dev/kvmd-* /run/kvmd/renegade-gpio2
sudo gpiodetect
curl -I http://127.0.0.1/
```

A redirect to `/login` is expected before authentication. For a full check, open the KVM console and confirm HDMI video, keyboard, mouse, and the two button pulses. Test the keyboard in the target PC's boot menu or UEFI to confirm that it works before the target's operating system loads. Reboot the Renegade once and repeat the checks to verify device naming and service startup.

To disable RocKVM, run `sudo tailscale serve --https=443 off` for its Serve endpoint, then `sudo systemctl disable --now rockvm-web rockvm` and `sudo systemctl stop rockvm-otg`. To restore the OTG port to host mode and re-enable I2S1, remove only `rockvm-usb-peripheral` from the `user_overlays` entry in `/boot/armbianEnv.txt` and reboot. If you used a spare card, shut down and swap back to your original card.

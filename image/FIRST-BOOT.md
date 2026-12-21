# Boot RocKVM from a microSD card

This image is for the **Libre Computer ROC-RK3328-CC Renegade**. It uses Armbian 26.11.3 Minimal with Debian 13 and includes PiKVM, uStreamer, the Renegade USB overlay, and Tailscale.

Download the `.img.xz` and its matching `.img.xz.sha256` from the same release. From the download directory on Linux, run `sha256sum -c RocKVM-Renegade-Armbian-26.11.3-trixie-arm64.img.xz.sha256`. On Windows, run `Get-FileHash .\RocKVM-Renegade-Armbian-26.11.3-trixie-arm64.img.xz -Algorithm SHA256` in PowerShell and compare the hash with the first value in the checksum file.

1. In Armbian Imager, select the local `RocKVM-Renegade-Armbian-26.11.3-trixie-arm64.img.xz` file and write it to a spare microSD card of **8 GB or larger**. Confirm the selected drive is the spare card. Flashing overwrites that card. Wait for verification to finish. [Armbian Imager instructions](https://docs.armbian.com/getting-started/writing-the-image/)
2. Boot the Renegade from the card with Ethernet connected. The board generates its SSH host keys as SSH starts. Sign in as `root` with Armbian's temporary password `1234`. Use an attached keyboard and display or SSH to the address assigned by your router. Follow Armbian's first-login wizard to create your local user and choose your password. [Armbian first boot and login](https://docs.armbian.com/getting-started/first-boot-and-login/)
3. Plug the USB HDMI capture dongle into the Renegade's blue USB 3.0 port. Run `sudo rockvm-setup` as your Armbian user and choose the browser password for the PiKVM `admin` account. The setup selects the capture dongle when there is only one candidate. If it lists multiple devices, rerun it with the exact capture device path. Use the wiring guide for the USB HID cable and isolated Power and Reset contacts. [RocKVM setup and wiring](../README.md)
4. From a browser on the same LAN, open `http://<board-ip>/`, replacing `<board-ip>` with the address your router assigned to the Renegade. Sign in as `admin` with the password from step 3. Use this HTTP endpoint on a trusted LAN.

5. For optional access over your tailnet, sign in to Tailscale and run:

   ```sh
   sudo tailscale up
   sudo tailscale serve --bg http://127.0.0.1:8080
   tailscale serve status
   ```

   Enable MagicDNS and HTTPS certificates for your tailnet if prompted. Open the HTTPS URL that Tailscale reports and log in as PiKVM `admin`. [Tailscale Serve documentation](https://tailscale.com/docs/features/tailscale-serve)

## First test

Check that the video appears, use the keyboard in the target PC's UEFI or boot menu, and test the two relay closures with a meter before connecting them to the motherboard. If HDMI capture works but keyboard and mouse do not, check `ls /sys/class/udc` and look for `ff580000.usb`. The [wiring guide](../README.md#diagnostics-and-rollback) lists the service logs and device paths to check.

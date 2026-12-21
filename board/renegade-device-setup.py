"""Find the Renegade GPIO bank by label before starting KVMD."""

import grp
import os
from pathlib import Path

import gpiod


def main():
    compatible = Path("/proc/device-tree/compatible").read_bytes().split(b"\0")
    if b"firefly,roc-rk3328-cc" not in compatible:
        raise SystemExit("Expected a ROC-RK3328-CC device tree")

    banks = []
    for path in Path("/dev").glob("gpiochip[0-9]*"):
        with gpiod.Chip(str(path)) as chip:
            if chip.get_info().label == "gpio2":
                banks.append(path)

    if len(banks) != 1:
        raise SystemExit(f"Expected one RK3328 gpio2 bank, found {banks}")

    bank = banks[0]
    with gpiod.Chip(str(bank)) as chip:
        for offset in (20, 21):
            line = chip.get_line_info(offset)
            if line.used:
                raise SystemExit(f"gpio2 line {offset} is in use by {line.consumer}")

    os.chown(bank, -1, grp.getgrnam("kvmd").gr_gid)
    bank.chmod(0o660)
    link = Path("/run/kvmd/renegade-gpio2")
    link.unlink(missing_ok=True)
    link.symlink_to(bank)


if __name__ == "__main__":
    main()

"""Check the staged filesystem and raw disk before publishing a release."""

import hashlib
import mmap
import os
from pathlib import Path
import re
import socket
import sys


# Exact PEM fingerprints of public fixtures shipped in libgnutls30t64's
# crypto self-tests and python3-aiohttp's examples/server.key.
PUBLIC_KEY_FIXTURES = {
    "91ea1699ff6b1a34b4a1d500a9c75a808441e47b9ea68da6fb0195e01ce1dc61",
    "d039c8119a029ab9f9c83c04d67002d887b6bc6026c4264402ab27cdf24cf138",
    "7c4c63ee462e0e700cd9e29c8e0f730b3f1b484c4abdd83f1e69fcd477c061fa",
    "ef237ea8db4f2ae9ee100e8ced96d29b5dceb0e6a948443e6b8a00b1791f9ec9",
    "fa0b06a72461ec0a963dcfccb8d5b61bd88a6074fc7271573bff68ab86b8c1af",
    "a4d138d7ef9748464117b44fb9c0a4b5b85a1599a127d02690abaa96d03c16e6",
    "5a09eb5df3674472eda0077d83cbccef72692c3d052ab393368ac57295439c58",
    "fed7079dd4491609e4c996e232f366ac434fa4cc9df19df363391d079d470964",
    "c7b037e63b203716c3c9effa7e9e0b7a4f9dfda3353cff0baf31a0f9c2d960d7",
}
PEM_HEADER = rb"-----BEGIN ((?:OPENSSH |RSA |EC |DSA |ENCRYPTED )?PRIVATE KEY)-----\r?\n"
PEM_KEY = re.compile(PEM_HEADER + rb"(?:[A-Za-z0-9+/=]{8,}\r?\n)+-----END \1-----")


def audit_filesystem(root):
    sensitive_files = [
        "etc/kvmd/htpasswd",
        "etc/kvmd/totp.secret",
        "var/lib/tailscale/tailscaled.state",
    ]
    findings = [name for name in sensitive_files if (root / name).exists()
                and (root / name).stat().st_size]
    if (root / "etc/machine-id").exists():
        findings.append("Machine ID file prevents Debian's SSH first-boot setup")
    for pattern in ("etc/ssh/ssh_host_*_key*", "home/*", "root/.ssh",
                    "root/*history", "root/.*history",
                    "etc/NetworkManager/system-connections/*"):
        findings.extend(str(path.relative_to(root)) for path in root.glob(pattern))
    accounts = (root / "etc/passwd").read_text().splitlines()
    if any(line.split(":")[5].startswith("/home/") for line in accounts):
        findings.append("Local user account in /etc/passwd")
    if not (root / "root/.not_logged_in_yet").exists():
        findings.append("Missing Armbian first-login marker")
    for unit in ("ssh.service", "ssh.socket"):
        dependency = root / f"etc/systemd/system/{unit}.wants/sshd-keygen.service"
        if not dependency.is_symlink():
            findings.append(f"Missing SSH key generation dependency for {unit}")
    firstrun = (root / "etc/default/armbian-firstrun").read_text().splitlines()
    if "OPENSSHD_REGENERATE_HOST_KEYS=false" not in firstrun:
        findings.append("Armbian would rotate keys after SSH starts")
    return findings


def audit_raw(path):
    patterns = {
        "Tailscale auth or API token": rb"tskey-(?:auth|api)-[A-Za-z0-9_-]{20,}",
        "GitHub token": rb"(?:gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{60,})",
        "AWS access key ID": rb"(?:AKIA|ASIA)[A-Z0-9]{16}\b",
    }
    markers = [socket.gethostname(), *os.environ.get("ROCKVM_AUDIT_MARKERS", "").splitlines()]
    with path.open("rb") as image, mmap.mmap(image.fileno(), 0, access=mmap.ACCESS_READ) as raw:
        findings = []
        fixture_count = 0
        for header in re.finditer(PEM_HEADER + rb"[A-Za-z0-9+/]{24}", raw):
            key = PEM_KEY.match(raw, header.start())
            if key and hashlib.sha256(key[0]).hexdigest() in PUBLIC_KEY_FIXTURES:
                fixture_count += 1
                continue
            findings.append(f"Unexpected private key material at byte {header.start()}")
        print(f"Recognized {fixture_count} public package key fixtures.")
        for label, pattern in patterns.items():
            if match := re.search(pattern, raw):
                findings.append(f"{label} at byte {match.start()}")
        for marker in dict.fromkeys(markers):
            if not marker:
                continue
            literal = marker.encode()
            bounded = re.compile(rb"(?<!\w)" + re.escape(literal) + rb"(?!\w)")
            offset = raw.find(literal)
            while offset >= 0:
                if bounded.match(raw, offset):
                    findings.append(f"Build host or user marker at byte {offset}")
                    break
                offset = raw.find(literal, offset + len(literal))
            if (offset := raw.find(marker.encode("utf-16le"))) >= 0:
                findings.append(f"UTF-16 build host or user marker at byte {offset}")
    return findings


if __name__ == "__main__":
    mode, filename = sys.argv[1:]
    checks = {"filesystem": audit_filesystem, "raw": audit_raw}
    if findings := checks[mode](Path(filename)):
        sys.exit("Image audit failed:\n" + "\n".join(findings))
    print(f"Image audit passed ({mode}).")

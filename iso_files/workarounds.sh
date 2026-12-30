#!/usr/bin/env bash
set -eoux pipefail

# just to be sure, we already remove this in the image
rm -f /usr/lib/systemd/system/flatpak-add-fedora-repos.service

. /etc/os-release
echo "Aurora release $VERSION_ID ($VERSION_CODENAME)" >/etc/system-release

# Create a custom MOTD for the live environment
# We don't want to use the ublue-motd on the live envs ttys
# Installed system still gets the normal motd from the container image
cat >/usr/share/ublue-os/motd/template.md <<'EOF'
# Aurora Live Environment

This is a live session. Nothing you change here is saved.

| Command | Description |
| ------- | ----------- |
| `sudo -i` | Root shell |
| `lsblk`| List disks and partitions |

- **Installer logs:** `/tmp/anaconda.log`, `/tmp/storage.log`, `/tmp/program.log`
- **Secure Boot key password (first boot):** `universalblue`
- **Documentation:** https://docs.getaurora.dev
- **Report a problem:** https://github.com/get-aurora-dev/iso/issues
EOF

# systemd-tmpfiles --create --boot --root=/mnt/sysroot --prefix=/var/home fails
rm -rf /mnt
mkdir -p -m 0755 /mnt

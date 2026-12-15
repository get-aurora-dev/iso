#!/usr/bin/env bash
set -eoux pipefail

# just to be sure, we already remove this in the image
rm -f /usr/lib/systemd/system/flatpak-add-fedora-repos.service

. /etc/os-release
echo "Aurora release $VERSION_ID ($VERSION_CODENAME)" >/etc/system-release

# systemd-tmpfiles --create --boot --root=/mnt/sysroot --prefix=/var/home fails
rm -rf /mnt
mkdir -p -m 0755 /mnt

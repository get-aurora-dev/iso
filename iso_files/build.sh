#!/usr/bin/bash

set -exo pipefail

{ export PS4='+( ${BASH_SOURCE}:${LINENO} ): ${FUNCNAME[0]:+${FUNCNAME[0]}(): }'; } 2>/dev/null

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Create the directory that /root is symlinked to
mkdir -p "$(realpath /root)"

# bwrap tries to write /proc/sys/user/max_user_namespaces which is mounted as ro
# so we need to remount it as rw
mount -o remount,rw /proc/sys

# debugging
trap 'tree /boot /usr/lib/efi' EXIT

# Install flatpaks if list exists
if [[ -f "$SCRIPT_DIR/flatpaks.list" ]]; then
    echo "Installing flatpaks..."
    xargs -r flatpak install -y --noninteractive < "$SCRIPT_DIR/flatpaks.list" || true
    # cleanup our leftovers
    rm -rf /flatpak-list
    # purely for debugging
    flatpak list --columns=runtime,app
fi

# Pull the container image to be installed
if [[ -n "${BASE_IMAGE:-}" ]]; then
    podman pull "${BASE_IMAGE}"
else
    # Fallback to reading image-info.json if BASE_IMAGE not set
    IMAGE_INFO="$(cat /usr/share/ublue-os/image-info.json)"
    IMAGE_TAG="$(jq -c -r '."image-tag"' <<<"$IMAGE_INFO")"
    IMAGE_REF="$(jq -c -r '."image-ref"' <<<"$IMAGE_INFO")"
    IMAGE_REF="${IMAGE_REF##*://}"
    podman pull "${IMAGE_REF}:${IMAGE_TAG}"
fi

ANACONDA=(
    anaconda-live
    anaconda-webui
    pykickstart # verify ks files
)

dnf config-manager setopt keepcache=1

# Firefox wants mozilla-openh264, install it from negativo
# Remove this when F46 lands
dnf install -y --enablerepo=fedora-multimedia mozilla-openh264

dnf install -y \
    dracut-live \
    livesys-scripts \
    git \
    jq \
    yq \
    rsync \
    desktop-file-utils \
    libblockdev-btrfs \
    libblockdev-lvm \
    libblockdev-dm \
    "${ANACONDA[@]}"

# Remove firefox afterwards
# FIXME: After F46 remove as anaconda-webui-opener-slitherer is pulled by anaconda and firefox is not a dependency anymore.
# https://bugzilla.redhat.com/show_bug.cgi?id=2569168
# https://fedoraproject.org/wiki/Changes/Anaconda_WebUI_Opener
rpm -e --nodeps firefox firefox-langpacks mozilla-openh264

# better to do the copy after installing packages so they can't be overwritten
cp -av /src/iso_files/system_files/* /

kernel=$(find /usr/lib/modules -maxdepth 1 -type d -printf '%P\n' | grep . | head -1)
DRACUT_NO_XATTR=1 dracut -v --force --zstd --reproducible --no-hostonly \
    --add "dmsquash-live dmsquash-live-autooverlay" \
    "/usr/lib/modules/${kernel}/initramfs.img" "${kernel}"

# Configure livesys-scripts
sed -i "s/^livesys_session=.*/livesys_session=kde/" /etc/sysconfig/livesys
systemctl enable livesys.service livesys-late.service

# Auto-login liveuser on text consoles (Ctrl+Alt+F2..F6)
# Fedora 45 uses kmscon now, not agetty
mkdir -p /etc/systemd/system/kmsconvt@.service.d
cat >/etc/systemd/system/kmsconvt@.service.d/autologin-liveuser.conf <<'EOF'
[Unit]
# liveuser is created at boot by livesys.service
After=livesys.service

[Service]
ExecStart=
ExecStart=kmscon --vt=%I --no-switchvt --login -- /usr/bin/login -p -f liveuser
EOF

# Run the configure/postrootfs hook
# We pass BASE_IMAGE so it can be used inside the script
export BASE_IMAGE="${BASE_IMAGE:-}"
bash \
  "$SCRIPT_DIR/undo-image.sh" && \
  "$SCRIPT_DIR/flatpak-mount-workaround.sh" && \
  "$SCRIPT_DIR/plasma-tweaks.sh" && \
  "$SCRIPT_DIR/workarounds.sh" && \
  "$SCRIPT_DIR/configure_iso_anaconda.sh" && \
  "$SCRIPT_DIR/smoke-tests.sh"

# image-builder needs gcdx64.efi / grub modules
_arch=$(uname -m)
if [[ $_arch == "x86_64" ]]; then
    dnf install -y grub2-efi-x64-cdboot
elif [[ $_arch == "aarch64" ]]; then
    dnf install -y grub2-efi-aa64-modules
fi

# image-builder expects the EFI directory to be in /boot/efi
mkdir -p /boot/efi
cp -av /usr/lib/efi/*/*/EFI /boot/efi/

# mokmanager is broken otherwise
# https://github.com/ublue-os/titanoboa/issues/155
if [[ $_arch == "x86_64" ]]; then
  cp -av /boot/efi/EFI/fedora/mmx64.efi  /boot/efi/EFI/BOOT/mmx64.efi
elif [[ $_arch == "aarch64" ]]; then
  cp -av /boot/efi/EFI/fedora/mmaa64.efi  /boot/efi/EFI/BOOT/mmaa64.efi
fi

# Copy in the iso config for image-builder
# titanoboa uses this to generate grub.cfg
mkdir -p /usr/lib/bootc-image-builder
cp "$SCRIPT_DIR/iso.yaml" /usr/lib/bootc-image-builder/iso.yaml

if [[ $_arch == "x86_64" ]]; then
  dnf -y install memtest86+
  cp -av "/usr/lib64/memtest86+/memtest86+x64.efi" /boot/efi/EFI/BOOT
  # we don't need it
  rm /boot/memtest86+x64.bin
  yq -i '
    .grub2.entries += [
      {
        "name": "Memory Test (memtest86+) (Turn off Secure Boot in BIOS/UEFI Firmware Settings)",
        "linux": "/EFI/BOOT/memtest86+x64.efi"
      }
    ] | (.grub2.entries[].name, .grub2.entries[].linux) style="double"
  ' /usr/lib/bootc-image-builder/iso.yaml
fi

# Remove fallback efi
_arch=$(uname -m)
if [[ $_arch == "x86_64" ]]; then
    cp -v /boot/efi/EFI/fedora/grubx64.efi /boot/efi/EFI/BOOT/fbx64.efi
elif [[ $_arch == "aarch64" ]]; then
    cp -v /boot/efi/EFI/fedora/grubaa64.efi /boot/efi/EFI/BOOT/fbaa64.efi
fi

# Set the timezone to UTC
rm -f /etc/localtime
systemd-firstboot --timezone UTC

mkdir -p /var/tmp
systemctl enable var-tmp.mount

#!/usr/bin/env bash

set -eoux pipefail

if [[ -n "${BASE_IMAGE:-}" ]]; then
    IMAGE_REF="${BASE_IMAGE%%:*}"
    IMAGE_TAG="${BASE_IMAGE##*:}"
else
    IMAGE_INFO="$(cat /usr/share/ublue-os/image-info.json)"
    IMAGE_TAG="$(jq -c -r '."image-tag"' <<<"$IMAGE_INFO")"
    IMAGE_REF="$(jq -c -r '."image-ref"' <<<"$IMAGE_INFO")"
    IMAGE_REF="${IMAGE_REF##*://}"
fi

sed -i 's/ANACONDA_PRODUCTVERSION=.*/ANACONDA_PRODUCTVERSION=""/' /usr/{,s}bin/liveinst || true

# Anaconda Profile Detection
mkdir -p /etc/anaconda/profile.d
tee /etc/anaconda/profile.d/aurora.conf <<'EOF'
# Anaconda configuration file for Aurora

[Profile]
# Define the profile.
profile_id = aurora

[Profile Detection]
# Match os-release values
os_id = aurora

[Network]
default_on_boot = FIRST_WIRED_WITH_LINK

[Bootloader]
efi_dir = fedora
menu_auto_hide = True

[Storage]
default_scheme = BTRFS
btrfs_compression = zstd:1
default_partitioning =
    /     (min 1 GiB, max 70 GiB)
    /home (min 500 MiB, free 50 GiB)
    /var  (btrfs)

# we should mostly use the same values as fedora-kde
[User Interface]
webui_web_engine = slitherer
hidden_spokes =
    NetworkSpoke
    PasswordSpoke
    UserSpoke
hidden_webui_pages =
    anaconda-screen-date-time
    anaconda-network
    anaconda-screen-accounts
EOF

# fix top bar not being set
# FIXME; why is this not falling back to fedora
cat > /usr/share/cockpit/branding/fedora/branding.css << 'EOF'
/* SPDX-License-Identifier: LGPL-2.1-or-later */

@import "anaconda-branding.css";
@import "anaconda-branding-compat.css";

#badge {
    inline-size: 225px;
    block-size: 80px;
    background-image: url("logo.png");
    background-size: contain;
    background-repeat: no-repeat;
}

.anaconda {
    /* Brand palette */
    --brand-default-light: #6c4794;
    --brand-default: #4172be;
    --brand-default-dark: #6c4794;
    .logo {
        background-image: url("logo.png");
    }
}
EOF

# Add StartupWMClass so the running anaconda window inherits the icon
desktop-file-edit \
    --set-key=Icon --set-value=/usr/share/icons/hicolor/scalable/apps/dev.getaurora.installer.svg \
    --set-key=StartupWMClass --set-value=slitherer \
    /usr/share/applications/liveinst.desktop

# Interactive Kickstart
tee -a /usr/share/anaconda/interactive-defaults.ks <<EOF
bootc --source-imgref=containers-storage:$IMAGE_REF:$IMAGE_TAG --target-imgref=$IMAGE_REF:$IMAGE_TAG
# https://discussion.fedoraproject.org/t/root-mount-options-are-ignored-in-fedora-atomic-desktops-42-and-later/148562
# using bootc kargs.d might be a pain later because they are added to every
# existing installation as well which for whatever reason might not be BTRFS
# and blow up
# this can probably be removed with F46
# https://bugzilla.redhat.com/show_bug.cgi?id=2332319
bootloader --append "rootflags=compress=zstd:1"
%include /usr/share/anaconda/post-scripts/install-flatpaks.ks
%include /usr/share/anaconda/post-scripts/restore-selinux-labels.ks
%include /usr/share/anaconda/post-scripts/secureboot-enroll-key.ks
# Must run last: set-kargs writes a new bootversion
%include /usr/share/anaconda/post-scripts/set-vconsole-keymap.ks
EOF

# Set the console keymap as a kernel argument so the LUKS prompt in the
# initramfs uses the keyboard layout chosen in the installer.
tee /usr/share/anaconda/post-scripts/set-vconsole-keymap.ks <<'EOF'
%post --erroronfail --nochroot
set -eoux pipefail

# With --nochroot, /etc is the live ISO's. Anaconda writes the selected
# keymap to the installed deployment, which is mounted at /mnt/sysroot
# (system_root); the ostree physical root is /mnt/sysimage (physical_root).
VCONSOLE_CONF="/mnt/sysroot/etc/vconsole.conf"
KEYMAP="$(. "$VCONSOLE_CONF" 2>/dev/null && echo "${KEYMAP:-}")"
if [[ -z "$KEYMAP" ]]; then
    echo "No KEYMAP set in $VCONSOLE_CONF. Skipping."
    exit 0
fi

# bootc install to-filesystem remounts the target filesystems read-only when
# it finishes, so /mnt/sysimage (and /mnt/sysimage/boot, where ostree writes
# the new boot/loader.N) must be made writable for set-kargs. Restore the
# read-only state afterwards.
RO_MOUNTS=()
while read -r target options; do
    if [[ ",$options," == *,ro,* ]]; then
        RO_MOUNTS+=("$target")
    fi
done < <(findmnt -rn -o TARGET,OPTIONS -R /mnt/sysimage)

restore_ro() {
    local m
    for m in "${RO_MOUNTS[@]}"; do
        mount -o remount,ro "$m" || echo "Warning: could not remount $m read-only"
    done
}
trap restore_ro EXIT

for m in "${RO_MOUNTS[@]}"; do
    echo "Remounting $m read-write"
    mount -o remount,rw "$m"
done

echo "Setting vconsole.keymap=$KEYMAP"
ostree admin --sysroot=/mnt/sysimage instutil set-kargs --merge "vconsole.keymap=$KEYMAP"
%end
EOF

# Install Flatpaks
tee /usr/share/anaconda/post-scripts/install-flatpaks.ks <<'EOF'
%post --erroronfail --nochroot
set -eoux pipefail
deployment="$(ostree rev-parse --repo=/mnt/sysimage/ostree/repo ostree/1/1/0)"
target="/mnt/sysimage/ostree/deploy/default/deploy/$deployment.0/var/lib/"
mkdir -p "$target"
systemctl stop var-lib-flatpak.mount
# selinux is nasty
rsync -aAXUHK --filter='-x security.selinux' /var/lib/flatpak "$target"
sync
%end
EOF

tee /usr/share/anaconda/post-scripts/restore-selinux-labels.ks  <<'EOF'
%post --erroronfail
set -eoux pipefail
# Make sure SELinux is disabled so restorecon can work.
setenforce 0 || true

# Fix critical policy-store labels.
restorecon -R /etc/selinux

# Properly restore SELinux labels for Flatpak.
restorecon -R /var/lib/flatpak
%end
EOF

# Enroll Secureboot Key
tee /usr/share/anaconda/post-scripts/secureboot-enroll-key.ks <<'EOF'
%post --erroronfail --nochroot
set -eoux pipefail

readonly ENROLLMENT_PASSWORD="universalblue"
readonly SECUREBOOT_KEY="/etc/pki/akmods/certs/akmods-ublue.der"

if [[ ! -d "/sys/firmware/efi" ]]; then
    echo "EFI mode not detected. Skipping key enrollment."
    exit 0
fi

if [[ ! -f "$SECUREBOOT_KEY" ]]; then
    echo "Secure boot key not provided: $SECUREBOOT_KEY"
    exit 0
fi

SYS_ID="$(cat /sys/devices/virtual/dmi/id/product_name)"
if [[ ":Jupiter:Galileo:" =~ ":$SYS_ID:" ]]; then
    echo "Steam Deck hardware detected. Skipping key enrollment."
    exit 0
fi

mokutil --timeout -1 || :
echo -e "$ENROLLMENT_PASSWORD\n$ENROLLMENT_PASSWORD" | mokutil --import "$SECUREBOOT_KEY" || :
%end
EOF

# debug
ksflatten -c /usr/share/anaconda/interactive-defaults.ks

ksvalidator /usr/share/anaconda/interactive-defaults.ks

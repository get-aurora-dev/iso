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
%include /usr/share/anaconda/post-scripts/secureboot-enroll-key.ks
# Must run last: set-kargs writes a new bootversion
%include /usr/share/anaconda/post-scripts/set-vconsole-keymap.ks
EOF

# debug
ksflatten -c /usr/share/anaconda/interactive-defaults.ks

ksvalidator /usr/share/anaconda/interactive-defaults.ks

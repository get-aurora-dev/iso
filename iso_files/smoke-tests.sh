#!/usr/bin/env bash

set -eoux pipefail

CHECK_FILES=()
# secureboot key that is enrolled on first-boot, we already have a test for
# kernel on the image build
stat /etc/pki/akmods/certs/akmods-ublue.der
CHECK_FILES+=("/etc/pki/akmods/certs/akmods-ublue.der")

# random stuff
CHECK_FILES+=("/etc/anaconda/profile.d/aurora.conf")
CHECK_FILES+=("/usr/share/anaconda/post-scripts/secureboot-enroll-key.ks")

stat "${CHECK_FILES[@]}"

# liveuser should be auto-logged in on text consoles
grep -q -- '-f liveuser' /etc/systemd/system/kmsconvt@.service.d/autologin-liveuser.conf
# logind spawns autovt@ on VT switch; make sure the drop-in above covers it
[[ "$(basename "$(readlink -f /etc/systemd/system/autovt@.service)")" == "kmsconvt@.service" ]]

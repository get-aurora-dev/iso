#!/usr/bin/env bash

set -eoux pipefail

# secureboot key that is enrolled on first-boot, we already have a test for
# kernel on the image build
stat /etc/pki/akmods/certs/akmods-ublue.der

# liveuser should be auto-logged in on text consoles
grep -q -- '--autologin liveuser' /etc/systemd/system/getty@.service.d/autologin-liveuser.conf

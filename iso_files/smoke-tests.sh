#!/usr/bin/env bash

set -eoux pipefail

# secureboot key that is enrolled on first-boot, we already have a test for
# kernel on the image build
stat /etc/pki/akmods/certs/akmods-ublue.der

# liveuser should be auto-logged in on text consoles
grep -q -- '-f liveuser' /etc/systemd/system/kmsconvt@.service.d/autologin-liveuser.conf
# logind spawns autovt@ on VT switch; make sure the drop-in above covers it
[[ "$(basename "$(readlink -f /etc/systemd/system/autovt@.service)")" == "kmsconvt@.service" ]]

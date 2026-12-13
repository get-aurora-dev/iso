%post --erroronfail --nochroot
set -eoux pipefail

# Set the console keymap as a kernel argument so the LUKS prompt in the
# initramfs uses the keyboard layout chosen in the installer.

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
